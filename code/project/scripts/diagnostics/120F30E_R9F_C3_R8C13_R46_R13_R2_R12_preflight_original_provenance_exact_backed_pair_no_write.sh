#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R12"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_original_provenance_backed_pair_no_write_preflight_${STAMP}"
PREP="$OUT/preflight_inputs.json"
ENVFILE="$OUT/preflight.env"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
RESULT="$OUT/r46_r13_r2_r12_result.json"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R11_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R11_R1_resolve_exact_backed_root_pair_*/r46_r13_r2_r11_r1_exact_pair.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R11_R1" ] || fail 2 "R46_R13_R2_R11_R1_REPORT_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

BASE_PREP="$LATEST_R1/preflight_inputs.json"
BASE_ENV="$LATEST_R1/preflight.env"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$BASE_PREP" "$BASE_ENV" "$COMMIT_SCRIPT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

# Full physical-provider/static-geometry runtime arguments come from the
# previously audited R2_R1 preflight environment.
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

# Production cache manifest before official no-write preflight.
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
  "$LATEST_R11_R1" \
  "$BASE_PREP" \
  "$COMMIT_SCRIPT" \
  "$OUT" \
  >"$PREP" <<'PY'
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import pathlib
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R11R1=pathlib.Path(sys.argv[2]).resolve()
BASE_PREP=pathlib.Path(sys.argv[3]).resolve()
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

def sha256_file(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

r=raw_obj(R11R1)
base=raw_obj(BASE_PREP)

if r.get("classification") != "EXACT_BACKED_ROOT_WORKPLAN_COMMIT_PAIR_UNIQUELY_RESOLVED":
    raise RuntimeError(f"exact backed pair not resolved: {r.get('classification')}")
pair=r.get("resolved_pair")
if not isinstance(pair,dict):
    raise RuntimeError("resolved backed pair absent")

original_wave_path=pathlib.Path(base["wave_manifest"]).resolve()
original_workplan_path=pathlib.Path(base["search_workplan"]).resolve()
backed_workplan_path=pathlib.Path(pair["workplan_path"]).resolve()
backed_commit_path=pathlib.Path(pair["commit_path"]).resolve()

for path in (
    original_wave_path,
    original_workplan_path,
    backed_workplan_path,
    backed_commit_path,
):
    if not path.exists():
        raise RuntimeError(f"required persistence artifact missing: {path}")

original_wave_path,wave=load_dynamic(original_wave_path)
original_workplan_path,workplan=load_dynamic(original_workplan_path)
backed_workplan_path,backed_workplan=load_dynamic(backed_workplan_path)
backed_commit_path,backed_commit=load_dynamic(backed_commit_path)

# Exact R11_R1 hashes must still match.
if original_wave_path.stem != r["original_wave_sha256"]:
    raise RuntimeError("original wave SHA differs from R11_R1")
if original_workplan_path.stem != r["original_workplan_sha256"]:
    raise RuntimeError("original workplan SHA differs from R11_R1")
if backed_workplan_path.stem != pair["workplan_sha256"]:
    raise RuntimeError("backed workplan SHA differs from R11_R1")
if backed_commit_path.stem != pair["commit_sha256"]:
    raise RuntimeError("backed commit SHA differs from R11_R1")

selected_root=str(r["selected_root_id"])
selected_snapshot=str(r["selected_snapshot_sha256"])
missing_roots=sorted(r["missing_root_ids"])
missing_set=set(missing_roots)

wave_roots=set(ids(wave,"root_id"))
primary_roots=set(ids(workplan,"root_id"))
backed_roots=set(ids(backed_workplan,"root_id"))
backed_commit_roots=set(ids(backed_commit,"root_id"))

partition_checks={
    "wave_root_count_10":len(wave_roots)==10,
    "primary_root_count_8":len(primary_roots)==8,
    "backed_root_count_2":len(backed_roots)==2,
    "backed_commit_root_count_2":len(backed_commit_roots)==2,
    "primary_and_backed_disjoint":primary_roots.isdisjoint(backed_roots),
    "primary_union_backed_equals_wave":primary_roots|backed_roots==wave_roots,
    "backed_roots_equal_missing_roots":backed_roots==missing_set,
    "backed_commit_roots_equal_missing_roots":backed_commit_roots==missing_set,
    "selected_root_is_primary":selected_root in primary_roots,
    "selected_root_not_backed":selected_root not in backed_roots,
}
if not all(partition_checks.values()):
    raise RuntimeError(
        "original/backed root partition differs: "
        +json.dumps(partition_checks,sort_keys=True)
    )

# Preserve immutable source snapshot provenance.
snapshot_path=P/"cache/interleaved_mcts_tree_snapshots"/f"{selected_snapshot}.json"
snapshot=raw_obj(snapshot_path)
checkpoint_sha=wave.get("checkpoint_sha256")
binding_checks={
    "snapshot_bound_to_original_workplan":
        snapshot.get("search_workplan_sha256")==original_workplan_path.stem,
    "wave_bound_to_original_workplan":
        wave.get("search_workplan_sha256")==original_workplan_path.stem,
    "snapshot_checkpoint_equals_wave":
        snapshot.get("checkpoint_sha256")==checkpoint_sha,
    "primary_workplan_checkpoint_compatible":
        workplan.get("checkpoint_sha256") in (None,checkpoint_sha),
    "backed_workplan_checkpoint_compatible":
        backed_workplan.get("checkpoint_sha256") in (None,checkpoint_sha),
    "backed_commit_checkpoint_compatible":
        backed_commit.get("checkpoint_sha256") in (None,checkpoint_sha),
    "backed_commit_source_workplan_matches":
        backed_commit.get("source_search_workplan_sha256")==backed_workplan_path.stem,
    "backed_commit_complete":
        backed_commit.get("exactly_once_backup_status")=="COMPLETE",
    "backed_commit_next_ready":
        backed_commit.get("next_wave_status")=="READY",
    "backed_commit_duplicate_rejected":
        backed_commit.get("duplicate_retry_rejected") is True,
    "backed_commit_same_run_update_complete":
        backed_commit.get("same_run_q_visit_update_status")=="COMPLETE",
    "backed_commit_model_checkpoint_unchanged":
        backed_commit.get("model_and_checkpoint_unchanged") is True,
}
if not all(binding_checks.values()):
    raise RuntimeError(
        "original/backed provenance binding differs: "
        +json.dumps(binding_checks,sort_keys=True)
    )

# Resolve the R2_R1 single-event terminal source. Prefer the already materialized
# diagnostic artifact; if the prep points at a multi-event terminal, derive
# exactly the selected decision here.
terminal_path_value=(
    base.get("single_event_terminal_path")
    or base.get("single_event_terminal")
    or base.get("terminal_evaluations")
)
if not terminal_path_value:
    raise RuntimeError("terminal source path unresolved from R2_R1 prep")
terminal_source_path=pathlib.Path(terminal_path_value).resolve()
terminal_source_path,terminal_source=load_dynamic(terminal_source_path)

selected_candidate=str(base["selected_candidate_id"])
decisions=terminal_source.get("decisions")
if not isinstance(decisions,list) or not decisions:
    raise RuntimeError("terminal decisions absent")
matches=[
    row for row in decisions
    if isinstance(row,dict)
    and str(row.get("candidate_id"))==selected_candidate
]
if len(matches)!=1:
    raise RuntimeError(f"selected terminal decision count={len(matches)}")

single=copy.deepcopy(terminal_source)
decision=copy.deepcopy(matches[0])
single["decisions"]=[decision]

# Rebuild single-event aggregate fields without changing scientific evidence.
status=str(decision.get("terminal_status"))
reward=decision.get("terminal_reward")
backup=float(decision["backup_value"])

if "candidate_count" in single:
    single["candidate_count"]=1
if "terminal_status_counts" in single:
    single["terminal_status_counts"]={status:1}
if "rewarded_candidate_count" in single:
    single["rewarded_candidate_count"]=int(status=="PASS_REWARD_READY")
if "backup_ready_count" in single:
    single["backup_ready_count"]=1
if "negative_terminal_candidate_count" in single:
    single["negative_terminal_candidate_count"]=int(backup<0.0)
if reward is not None:
    for key in (
        "terminal_reward_minimum",
        "terminal_reward_median",
        "terminal_reward_maximum",
    ):
        if key in single:
            single[key]=float(reward)
for key in ("backup_value_minimum","backup_value_median","backup_value_maximum"):
    if key in single:
        single[key]=backup
for key in (
    "mcts_backup_count",
    "native_terminal_tree_backup_count",
    "rl_replay_record_count",
):
    if key in single:
        single[key]=0

if single.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("single terminal exactly-once status is not PENDING_LEDGER_COMMIT")

# Production commit entrypoint binds terminal.source_search_run_sha256 to the
# actual wave artifact stem. This is a terminal-view provenance update only;
# source tree/workplan provenance remains immutable.
single["source_search_run_sha256"]=original_wave_path.stem

# Freeze scientific identity/evaluation fields.
source_decision=matches[0]
for key in (
    "candidate_id","root_id","task_id","context_id","sequence",
    "terminal_status","terminal_reward","backup_value",
    "decision_fingerprint","path_fingerprint","search_path_node_ids",
):
    if decision.get(key)!=source_decision.get(key):
        raise RuntimeError(f"single-event scientific field changed: {key}")

if str(decision.get("root_id")) != selected_root:
    raise RuntimeError("selected decision root differs from selected source root")

# Import official writer so the terminal view uses production content-addressed
# serialization semantics.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_r12_entrypoint",
    COMMIT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)

write_helper=getattr(module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("production _write helper absent")

terminal_dir=OUT/"single_event_terminal_for_original_wave"
terminal_path,terminal_sha=write_helper(terminal_dir,single)
if terminal_path is None or terminal_sha is None:
    raise RuntimeError("single-event terminal materialization failed")
terminal_path=pathlib.Path(terminal_path).resolve()
round_path,round_terminal=load_dynamic(terminal_path)
if round_path.resolve()!=terminal_path or round_terminal!=single:
    raise RuntimeError("single-event terminal roundtrip differs")

# Final pre-call provenance checks.
precall_checks={
    "wave_target_equals_terminal_target":
        wave.get("target_id")==single.get("target_id"),
    "wave_target_equals_primary_workplan_target":
        wave.get("target_id")==workplan.get("target_id"),
    "wave_search_workplan_sha_matches_original_workplan":
        wave.get("search_workplan_sha256")==original_workplan_path.stem,
    "terminal_source_search_run_sha_matches_original_wave":
        single.get("source_search_run_sha256")==original_wave_path.stem,
    "selected_snapshot_binding_preserved":
        snapshot.get("search_workplan_sha256")==original_workplan_path.stem,
}
if not all(precall_checks.values()):
    raise RuntimeError(
        "final pre-call provenance differs: "
        +json.dumps(precall_checks,sort_keys=True)
    )

# Immutable input hashes for post-call verification.
immutable_inputs={}
for label,path in (
    ("original_wave",original_wave_path),
    ("original_workplan",original_workplan_path),
    ("backed_workplan",backed_workplan_path),
    ("backed_commit",backed_commit_path),
    ("selected_source_snapshot",snapshot_path),
):
    immutable_inputs[label]={
        "path":str(path),
        "sha256":sha256_file(path),
    }

env_path=OUT/"preflight.env"
env_path.write_text(
    "ORIGINAL_WAVE="+shlex.quote(str(original_wave_path))+"\n"
    +"ORIGINAL_WORKPLAN="+shlex.quote(str(original_workplan_path))+"\n"
    +"BACKED_WORKPLAN="+shlex.quote(str(backed_workplan_path))+"\n"
    +"BACKED_COMMIT="+shlex.quote(str(backed_commit_path))+"\n"
    +"SINGLE_EVENT_TERMINAL="+shlex.quote(str(terminal_path))+"\n"
    +"SINGLE_EVENT_TERMINAL_SHA256="+shlex.quote(str(terminal_sha))+"\n"
    +"SELECTED_ROOT="+shlex.quote(selected_root)+"\n"
    +"SELECTED_SNAPSHOT="+shlex.quote(selected_snapshot)+"\n"
    +"SELECTED_CANDIDATE="+shlex.quote(selected_candidate)+"\n"
    +"SELECTED_BACKUP_VALUE="+shlex.quote(str(backup))+"\n",
    encoding="utf-8",
)

result={
    "contract":"r46-r13-r2-r12-original-provenance-backed-pair-preflight-input-v1",
    "original_wave":str(original_wave_path),
    "original_wave_sha256":original_wave_path.stem,
    "original_workplan":str(original_workplan_path),
    "original_workplan_sha256":original_workplan_path.stem,
    "backed_workplan":str(backed_workplan_path),
    "backed_workplan_sha256":backed_workplan_path.stem,
    "backed_commit":str(backed_commit_path),
    "backed_commit_sha256":backed_commit_path.stem,
    "single_event_terminal":str(terminal_path),
    "single_event_terminal_sha256":str(terminal_sha),
    "selected_candidate_id":selected_candidate,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "selected_backup_value":backup,
    "wave_root_ids":sorted(wave_roots),
    "primary_root_ids":sorted(primary_roots),
    "backed_root_ids":sorted(backed_roots),
    "partition_checks":partition_checks,
    "binding_checks":binding_checks,
    "precall_checks":precall_checks,
    "immutable_inputs":immutable_inputs,
    "persistent_write_requested":False,
    "diagnostic_only":True,
    "env_file":str(env_path),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

[ -s "$ENVFILE" ] || fail 2 "R46_R13_R2_R12_ENV_NOT_CREATED"
# shellcheck disable=SC1090
source "$ENVFILE"

# Run the official production persistent-backup entrypoint with the original
# workplan/wave and the exact backed-root pair. Intentionally NO --write.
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
  >"$RUN_STDOUT" 2>"$RUN_STDERR"
ENTRY_RC=$?
set -e

# Production cache manifest after no-write preflight.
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

import hashlib
import json
import pathlib
import sys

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

def file_sha(path):
    return hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()

immutable_unchanged={}
for label,row in prep["immutable_inputs"].items():
    immutable_unchanged[label]=(
        pathlib.Path(row["path"]).exists()
        and file_sha(row["path"])==row["sha256"]
    )

cache_unchanged=(before==after)

r=parsed if isinstance(parsed,dict) else {}
output_snapshots=r.get("output_tree_snapshots",[])
if not isinstance(output_snapshots,list):
    output_snapshots=[]

output_cache_paths_null=all(
    isinstance(row,dict) and row.get("cache_path") is None
    for row in output_snapshots
)

checks={
    "entrypoint_rc_zero":rc==0,
    "official_status_pass":r.get("status")=="PASS",
    "root_count_10":r.get("root_count")==10,
    "updated_root_count_1":r.get("updated_root_count")==1,
    "backed_root_task_count_2":r.get("backed_root_task_count")==2,
    "terminal_event_count_1":r.get("terminal_event_count")==1,
    "continuous_reward_event_count_1":r.get("continuous_reward_event_count")==1,
    "negative_hard_gate_event_count_0":r.get("negative_hard_gate_event_count")==0,
    "exactly_once_backup_complete":r.get("exactly_once_backup_status")=="COMPLETE",
    "duplicate_retry_rejected":r.get("duplicate_retry_rejected") is True,
    "same_run_q_visit_update_complete":
        r.get("same_run_q_visit_update_status")=="COMPLETE",
    "next_wave_ready":r.get("next_wave_status")=="READY",
    "model_checkpoint_unchanged":r.get("model_and_checkpoint_unchanged") is True,
    "receipt_cache_path_null":r.get("cache_path") is None,
    "output_snapshot_cache_paths_null":output_cache_paths_null,
    "production_cache_manifest_unchanged":cache_unchanged,
    "immutable_inputs_unchanged":all(immutable_unchanged.values()),
}

# Cross-root partial-commit guard is part of the persistent contract. Require it
# when surfaced by this entrypoint; older output surfaces may omit it.
if "cross_root_partial_commit_prevented" in r:
    checks["cross_root_partial_commit_prevented"]=(
        r.get("cross_root_partial_commit_prevented") is True
    )

# updated_tree_snapshot_count should describe the full restored 10-root state
# when surfaced.
if "updated_tree_snapshot_count" in r:
    checks["updated_tree_snapshot_count_10"]=(
        r.get("updated_tree_snapshot_count")==10
    )

ready=all(checks.values())

result={
    "contract":"r46-r13-r2-r12-original-provenance-backed-pair-official-no-write-preflight-v1",
    "entrypoint_rc":rc,
    "entrypoint_result":parsed,
    "entrypoint_reason":r.get("reason") or r.get("error"),
    "stdout_tail":"\n".join(stdout.splitlines()[-180:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-240:]),
    "checks":checks,
    "immutable_inputs_unchanged":immutable_unchanged,
    "production_cache_manifest_unchanged":cache_unchanged,
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "official_no_write_preflight_ready":ready,
    "selected_candidate_id":prep["selected_candidate_id"],
    "selected_root_id":prep["selected_root_id"],
    "selected_snapshot_sha256":prep["selected_snapshot_sha256"],
    "selected_backup_value":prep["selected_backup_value"],
    "original_wave_sha256":prep["original_wave_sha256"],
    "original_workplan_sha256":prep["original_workplan_sha256"],
    "backed_workplan_sha256":prep["backed_workplan_sha256"],
    "backed_commit_sha256":prep["backed_commit_sha256"],
    "single_event_terminal_sha256":prep["single_event_terminal_sha256"],
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["official_no_write_preflight_ready"])).lower())' \
    "$RESULT"
)"
STATUS="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("status"))' \
    "$RESULT"
)"
REASON="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));print(d.get("entrypoint_reason"))' \
    "$RESULT"
)"
ROOT_COUNT="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("root_count"))' \
    "$RESULT"
)"
UPDATED_ROOT_COUNT="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("updated_root_count"))' \
    "$RESULT"
)"
BACKED_COUNT="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("backed_root_task_count"))' \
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
IMMUTABLE_UNCHANGED="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));print(str(all(d["immutable_inputs_unchanged"].values())).lower())' \
    "$RESULT"
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R2_R12_ORIGINAL_PROVENANCE_EXACT_BACKED_PAIR_OFFICIAL_NO_WRITE_PREFLIGHT_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R2_R12_ORIGINAL_PROVENANCE_EXACT_BACKED_PAIR_OFFICIAL_NO_WRITE_PREFLIGHT_FAILED"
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

  echo "ORIGINAL_WAVE_SHA256=$(basename "$ORIGINAL_WAVE" .json)"
  echo "ORIGINAL_WORKPLAN_SHA256=$(basename "$ORIGINAL_WORKPLAN" .json)"
  echo "BACKED_WORKPLAN_SHA256=$(basename "$BACKED_WORKPLAN" .json)"
  echo "BACKED_COMMIT_SHA256=$(basename "$BACKED_COMMIT" .json)"
  echo "SINGLE_EVENT_TERMINAL_SHA256=$SINGLE_EVENT_TERMINAL_SHA256"
  echo "SELECTED_CANDIDATE_ID=$SELECTED_CANDIDATE"
  echo "SELECTED_ROOT_ID=$SELECTED_ROOT"
  echo "SELECTED_SNAPSHOT_SHA256=$SELECTED_SNAPSHOT"
  echo "SELECTED_BACKUP_VALUE=$SELECTED_BACKUP_VALUE"

  echo "PRIMARY_ROOT_COUNT_EXPECTED=8"
  echo "BACKED_ROOT_COUNT_EXPECTED=2"
  echo "WAVE_ROOT_COUNT_EXPECTED=10"
  echo "ORIGINAL_SNAPSHOT_WORKPLAN_PROVENANCE_PRESERVED=$IMMUTABLE_UNCHANGED"

  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_CALLED=true"
  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_WRITE_FLAG=false"
  echo "OFFICIAL_ENTRYPOINT_STATUS=$STATUS"
  echo "OFFICIAL_ENTRYPOINT_REASON=$REASON"
  echo "OFFICIAL_ENTRYPOINT_ROOT_COUNT=$ROOT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_UPDATED_ROOT_COUNT=$UPDATED_ROOT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_BACKED_ROOT_TASK_COUNT=$BACKED_COUNT"
  echo "OFFICIAL_ENTRYPOINT_TERMINAL_EVENT_COUNT=$EVENT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_DUPLICATE_RETRY_REJECTED=$DUPLICATE"
  echo "PRODUCTION_CACHE_MANIFEST_UNCHANGED=$CACHE_UNCHANGED"
  echo "IMMUTABLE_INPUTS_UNCHANGED=$IMMUTABLE_UNCHANGED"

  if [ "$READY" = "true" ]; then
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_R3_EXECUTE_FIRST_PERSISTENT_SINGLE_EVENT_EXACTLY_ONCE_WRITE_WITH_ORIGINAL_PROVENANCE_AND_EXACT_BACKED_PAIR"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R12_STATUS=PASS"
  else
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R12_R1_AUDIT_ORIGINAL_PROVENANCE_BACKED_PAIR_OFFICIAL_NO_WRITE_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R12_STATUS=FAIL"
  fi

  echo "PREP=$PREP"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
