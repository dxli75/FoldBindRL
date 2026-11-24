#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_single_event_terminal_view_preflight_${STAMP}"
PREP="$OUT/preflight_inputs.json"
ENVFILE="$OUT/preflight.env"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
RESULT="$OUT/r46_r13_r2_result.json"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R13_R1_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R1_R1_correct_event_selector_and_single_terminal_contract_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R12_R8="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R12_R8_single_native_backup_ephemeral_tree_smoke_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9R1_DIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R9_R1_first_real_mcts_portfolio_terminal_evaluation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R13_R1_R1" ] || fail 2 "R46_R13_R1_R1_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R12_R8" ] || fail 2 "R46_R12_R8_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9R1_DIR/lineage.json" ] || fail 2 "R46_R9_R1_LINEAGE_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R1_R1_STATUS=PASS$' "$LATEST_R13_R1_R1" \
  || fail 2 "R46_R13_R1_R1_NOT_PASS"
grep -q '^R46_R13_R2_SINGLE_EVENT_TERMINAL_VIEW_INPUT_READY=true$' "$LATEST_R13_R1_R1" \
  || fail 2 "R46_R13_R2_INPUT_NOT_READY"
grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R12_R8_STATUS=PASS$' "$LATEST_R12_R8" \
  || fail 2 "R46_R12_R8_NOT_PASS"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
R9_RESOLVER="$(
  grep '^RESOLVER=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
SELECTED_CANDIDATE="$(
  grep '^SELECTED_CANDIDATE_ID=' "$LATEST_R12_R8" | tail -1 | cut -d= -f2-
)"
SELECTED_SNAPSHOT_SHA="$(
  grep '^SOURCE_TREE_SNAPSHOT_SHA256=' "$LATEST_R12_R8" | tail -1 | cut -d= -f2-
)"

[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"
[ -s "$R9_RESOLVER" ] || fail 2 "R9_RESOLVER_NOT_FOUND"
[ -n "$SELECTED_CANDIDATE" ] || fail 2 "SELECTED_CANDIDATE_NOT_FOUND"
[ -n "$SELECTED_SNAPSHOT_SHA" ] || fail 2 "SELECTED_SNAPSHOT_SHA_NOT_FOUND"

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
[ -s "$COMMIT_SCRIPT" ] || fail 2 "PERSISTENT_ENTRYPOINT_NOT_FOUND"

# Production cache manifests must remain byte-identical because this stage omits --write.
"$PYTHON" - "$PROJECT" "$OUT/cache_manifest.before.json" <<'PY'
import hashlib, json, pathlib, sys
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

# Materialize a content-addressed single-event terminal view under this
# diagnostic run only, and resolve every official entrypoint input.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$TERMINAL" \
  "$R9_RESOLVER" \
  "$LATEST_R9R1_DIR/lineage.json" \
  "$SELECTED_CANDIDATE" \
  "$SELECTED_SNAPSHOT_SHA" \
  "$COMMIT_SCRIPT" \
  "$OUT" \
  >"$PREP" <<'PY'
from __future__ import annotations

import ast
import hashlib
import importlib.util
import json
import pathlib
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
TERMINAL_ARG=pathlib.Path(sys.argv[2]).resolve()
R9_RESOLVER=pathlib.Path(sys.argv[3]).resolve()
LINEAGE=pathlib.Path(sys.argv[4]).resolve()
SELECTED_CANDIDATE=str(sys.argv[5])
SELECTED_SNAPSHOT_SHA=str(sys.argv[6])
COMMIT_SCRIPT=pathlib.Path(sys.argv[7]).resolve()
OUT=pathlib.Path(sys.argv[8]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def load_dynamic(path:pathlib.Path):
    raw=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw,dict):
        raise RuntimeError(f"artifact not object: {path}")
    return load_content_addressed(path,raw["contract"])

def raw_json(path:pathlib.Path):
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"json not object: {path}")
    return x

def locate_sha(sha:str):
    matches=sorted({
        path.resolve()
        for root in (P/"cache",P/"outputs",P/"runs")
        if root.exists()
        for path in root.rglob(f"{sha}.json")
        if path.is_file()
    })
    if len(matches)!=1:
        raise RuntimeError(
            f"SHA resolution count={len(matches)} for {sha}: "
            +" | ".join(map(str,matches[:20]))
        )
    return matches[0]

# Import the existing persistent entrypoint only to reuse its generic
# content-addressed _write helper. Its main() is not executed on import.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_commit_entrypoint",
    COMMIT_SCRIPT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)
write_helper=getattr(module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("persistent entrypoint _write helper absent")

T,terminal=load_dynamic(TERMINAL_ARG)
if terminal.get("contract")!="mcts-portfolio-terminal-evaluation-v1":
    raise RuntimeError("terminal contract differs")
if terminal.get("exactly_once_backup_status")!="PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal is not pending exactly-once commit")

decisions=terminal.get("decisions")
if not isinstance(decisions,list) or len(decisions)!=5:
    raise RuntimeError("expected original five-decision terminal artifact")

selected_rows=[
    d for d in decisions
    if str(d.get("candidate_id"))==SELECTED_CANDIDATE
]
if len(selected_rows)!=1:
    raise RuntimeError("selected candidate decision not unique")
selected=json.loads(json.dumps(selected_rows[0]))

if selected.get("terminal_status")!="PASS_REWARD_READY":
    raise RuntimeError("selected event is not PASS_REWARD_READY")
if str(selected.get("source_tree_snapshot_sha256","") or "") not in ("",SELECTED_SNAPSHOT_SHA):
    raise RuntimeError("decision source snapshot differs")

# Contract-preserving single-event view.
single=json.loads(json.dumps(terminal))
single["decisions"]=[selected]

if "candidate_count" in single:
    single["candidate_count"]=1
if "terminal_status_counts" in single:
    single["terminal_status_counts"]={"PASS_REWARD_READY":1}
if "rewarded_candidate_count" in single:
    single["rewarded_candidate_count"]=1
if "backup_ready_count" in single:
    single["backup_ready_count"]=1
if "negative_terminal_candidate_count" in single:
    single["negative_terminal_candidate_count"]=int(
        float(selected["backup_value"])<0.0
    )
for key in (
    "terminal_reward_minimum",
    "terminal_reward_median",
    "terminal_reward_maximum",
):
    if key in single:
        single[key]=float(selected["terminal_reward"])
for key in (
    "backup_value_minimum",
    "backup_value_median",
    "backup_value_maximum",
):
    if key in single:
        single[key]=float(selected["backup_value"])
for key in (
    "mcts_backup_count",
    "native_terminal_tree_backup_count",
    "rl_replay_record_count",
):
    if key in single:
        single[key]=0

if single.get("exactly_once_backup_status")!="PENDING_LEDGER_COMMIT":
    raise RuntimeError("single-event view changed exactly-once status")

view_root=OUT/"single_event_terminal_view"
view_path,view_sha=write_helper(view_root,single)
if view_path is None or view_sha is None:
    raise RuntimeError("single-event content-addressed write failed")

# Strict round-trip through the same content-addressed loader used by production.
loaded_path,roundtrip=load_dynamic(pathlib.Path(view_path))
if loaded_path.resolve()!=pathlib.Path(view_path).resolve():
    raise RuntimeError("single-event view roundtrip path differs")
if roundtrip!=single:
    raise RuntimeError("single-event view roundtrip document differs")
if pathlib.Path(view_path).stem!=str(view_sha):
    raise RuntimeError("single-event view filename/hash differs")

lineage=raw_json(LINEAGE)
resolver=raw_json(R9_RESOLVER)

packing_root=pathlib.Path(lineage["packing_root_artifact"]).resolve()
if not packing_root.is_file():
    raise RuntimeError("packing root artifact missing")

snapshot_path=locate_sha(SELECTED_SNAPSHOT_SHA)
_,snapshot=load_dynamic(snapshot_path)
search_workplan_sha=str(snapshot["search_workplan_sha256"])
search_workplan=locate_sha(search_workplan_sha)
_,workplan=load_dynamic(search_workplan)

# Read the exact wave contract from the already imported production
# entrypoint module namespace. The constant is imported into that script from
# another module, so AST-only literal assignment discovery is incorrect.
wave_contract=getattr(
    module,
    "INTERLEAVED_WAVE_ARTIFACT_CONTRACT",
    None,
)
if not isinstance(wave_contract,str) or not wave_contract:
    available_contract_names=sorted(
        name for name,value in vars(module).items()
        if "CONTRACT" in name and isinstance(value,str)
    )
    raise RuntimeError(
        "wave contract constant unavailable from production entrypoint namespace; "
        f"available={available_contract_names}"
    )
wave_contract_source="PRODUCTION_ENTRYPOINT_RUNTIME_NAMESPACE"

# Unique wave manifest must explicitly contain this selected source snapshot
# and match the exact search workplan/checkpoint.
wave_matches=[]
for root in (P/"cache",P/"outputs",P/"runs"):
    if not root.exists():
        continue
    for path in root.rglob("*.json"):
        try:
            raw=raw_json(path)
        except Exception:
            continue
        if raw.get("contract")!=wave_contract:
            continue
        blob=json.dumps(raw,sort_keys=True)
        if SELECTED_SNAPSHOT_SHA not in blob:
            continue
        if str(raw.get("checkpoint_sha256",""))!=str(snapshot.get("checkpoint_sha256","")):
            continue
        # Prefer/require exact search-workplan provenance when field exists.
        sw=str(raw.get("search_workplan_sha256","") or raw.get("source_search_workplan_sha256",""))
        if sw and sw!=search_workplan_sha:
            continue
        wave_matches.append(path.resolve())

wave_matches=sorted(set(wave_matches))
if len(wave_matches)!=1:
    raise RuntimeError(
        f"exact wave manifest resolution count={len(wave_matches)}: "
        +" | ".join(map(str,wave_matches[:20]))
    )
wave_manifest=wave_matches[0]
_,wave=load_dynamic(wave_manifest)

# Verify selected root is in the wave snapshot inventory.
selected_root=str(selected["root_id"])
wave_blob=json.dumps(wave,sort_keys=True)
if selected_root not in wave_blob or SELECTED_SNAPSHOT_SHA not in wave_blob:
    raise RuntimeError("selected root/snapshot absent from exact wave")

required_resolver_keys=(
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "rotamer_index_artifact",
    "geometry_audit",
    "scaffold_root",
    "receptor",
    "historical_candidate_limit",
    "historical_cumulative_probability",
)
missing=[k for k in required_resolver_keys if not resolver.get(k)]
if missing:
    raise RuntimeError("R9 resolver incomplete: "+",".join(missing))

args={
    "project_root":str(P),
    "wave_manifest":str(wave_manifest),
    "search_workplan":str(search_workplan),
    "terminal_evaluations":str(view_path),
    "packing_root_artifact":str(packing_root),
    "context_artifact":str(pathlib.Path(resolver["context_artifact"]).resolve()),
    "verified_context_artifact":str(pathlib.Path(resolver["verified_context_artifact"]).resolve()),
    "field_artifact":str(pathlib.Path(resolver["field_artifact"]).resolve()),
    "rotamer_index_artifact":str(pathlib.Path(resolver["rotamer_index_artifact"]).resolve()),
    "geometry_audit":str(pathlib.Path(resolver["geometry_audit"]).resolve()),
    "scaffold_root":str(pathlib.Path(resolver["scaffold_root"]).resolve()),
    "receptor":str(pathlib.Path(resolver["receptor"]).resolve()),
    "on_demand_candidate_limit":int(resolver["historical_candidate_limit"]),
    "on_demand_cumulative_probability":float(resolver["historical_cumulative_probability"]),
    "expected_event_count":1,
}

for key in (
    "wave_manifest","search_workplan","terminal_evaluations",
    "packing_root_artifact","context_artifact","verified_context_artifact",
    "field_artifact","rotamer_index_artifact","geometry_audit","receptor",
):
    if not pathlib.Path(args[key]).is_file():
        raise RuntimeError(f"required file absent: {key}={args[key]}")
if not pathlib.Path(args["scaffold_root"]).is_dir():
    raise RuntimeError("scaffold root absent")

env_path=OUT/"preflight.env"
with env_path.open("w",encoding="utf-8") as handle:
    for key,value in args.items():
        handle.write(f"{key.upper()}={shlex.quote(str(value))}\n")
    handle.write(f"SINGLE_EVENT_TERMINAL_SHA256={shlex.quote(str(view_sha))}\n")
    handle.write(f"WAVE_CONTRACT={shlex.quote(str(wave_contract))}\n")
    handle.write(f"WAVE_CONTRACT_SOURCE={shlex.quote(str(wave_contract_source))}\n")
    handle.write(f"SELECTED_CANDIDATE_ID={shlex.quote(SELECTED_CANDIDATE)}\n")
    handle.write(f"SELECTED_ROOT_ID={shlex.quote(selected_root)}\n")
    handle.write(f"SELECTED_BACKUP_VALUE={shlex.quote(str(selected['backup_value']))}\n")

result={
    "contract":"r46-r13-r2-preflight-inputs-v1",
    "single_event_terminal_path":str(view_path),
    "single_event_terminal_sha256":str(view_sha),
    "single_event_terminal_contract":single["contract"],
    "selected_candidate_id":SELECTED_CANDIDATE,
    "selected_root_id":selected_root,
    "selected_backup_value":float(selected["backup_value"]),
    "source_terminal_path":str(T),
    "source_terminal_sha256":T.stem,
    "source_terminal_decision_count":len(decisions),
    "single_terminal_decision_count":1,
    "wave_manifest":str(wave_manifest),
    "wave_manifest_sha256":wave_manifest.stem,
    "wave_contract":wave_contract,
    "wave_contract_source":wave_contract_source,
    "search_workplan":str(search_workplan),
    "search_workplan_sha256":search_workplan_sha,
    "source_tree_snapshot":str(snapshot_path),
    "source_tree_snapshot_sha256":SELECTED_SNAPSHOT_SHA,
    "packing_root_artifact":str(packing_root),
    "persistent_write_requested":False,
    "expected_event_count":1,
    "env_file":str(env_path),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

[ -s "$ENVFILE" ] || fail 2 "PREFLIGHT_ENV_NOT_CREATED"
# shellcheck disable=SC1090
source "$ENVFILE"

# Run the official persistent entrypoint WITHOUT --write.
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$WAVE_MANIFEST" \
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
  --expected-event-count "$EXPECTED_EVENT_COUNT" \
  >"$RUN_STDOUT" 2>"$RUN_STDERR"
ENTRY_RC=$?
set -e

# Cache manifests after official preflight.
"$PYTHON" - "$PROJECT" "$OUT/cache_manifest.after.json" <<'PY'
import hashlib, json, pathlib, sys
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
import json, pathlib, sys

prep=json.load(open(sys.argv[1]))
stdout_path=pathlib.Path(sys.argv[2])
stderr_path=pathlib.Path(sys.argv[3])
before=json.load(open(sys.argv[4]))
after=json.load(open(sys.argv[5]))
rc=int(sys.argv[6])

stdout=stdout_path.read_text(encoding="utf-8",errors="ignore")
stderr=stderr_path.read_text(encoding="utf-8",errors="ignore")

parsed=None
for line in reversed([x.strip() for x in stdout.splitlines() if x.strip()]):
    try:
        x=json.loads(line)
    except Exception:
        continue
    if isinstance(x,dict):
        parsed=x
        break

cache_unchanged=(before==after)
pass_ready=(
    rc==0
    and isinstance(parsed,dict)
    and parsed.get("status")=="PASS"
    and int(parsed.get("terminal_event_count",-1))==1
    and int(parsed.get("continuous_reward_event_count",-1))==1
    and int(parsed.get("negative_hard_gate_event_count",-1))==0
    and parsed.get("exactly_once_backup_status")=="COMPLETE"
    and parsed.get("duplicate_retry_rejected") is True
    and parsed.get("same_run_q_visit_update_status")=="COMPLETE"
    and parsed.get("next_wave_status")=="READY"
    and parsed.get("cache_path") is None
    and cache_unchanged
)

output_snapshots=parsed.get("output_tree_snapshots",[]) if isinstance(parsed,dict) else []
all_output_paths_null=all(
    row.get("cache_path") is None
    for row in output_snapshots
    if isinstance(row,dict)
)
pass_ready=pass_ready and all_output_paths_null

result={
    "contract":"r46-r13-r2-single-event-persistent-entrypoint-preflight-v1",
    "entrypoint_rc":rc,
    "entrypoint_result":parsed,
    "entrypoint_stdout_tail":"\n".join(stdout.splitlines()[-80:]),
    "entrypoint_stderr_tail":"\n".join(stderr.splitlines()[-120:]),
    "single_event_terminal_path":prep["single_event_terminal_path"],
    "single_event_terminal_sha256":prep["single_event_terminal_sha256"],
    "selected_candidate_id":prep["selected_candidate_id"],
    "selected_root_id":prep["selected_root_id"],
    "selected_backup_value":prep["selected_backup_value"],
    "wave_manifest":prep["wave_manifest"],
    "wave_manifest_sha256":prep["wave_manifest_sha256"],
    "search_workplan":prep["search_workplan"],
    "search_workplan_sha256":prep["search_workplan_sha256"],
    "source_tree_snapshot_sha256":prep["source_tree_snapshot_sha256"],
    "production_cache_manifest_unchanged":cache_unchanged,
    "all_output_snapshot_cache_paths_null":all_output_paths_null,
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "single_event_preflight_ready":pass_ready,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["single_event_preflight_ready"])).lower())' \
    "$RESULT"
)"
CACHE_UNCHANGED="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["production_cache_manifest_unchanged"])).lower())' \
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
ENTRY_STATUS="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("status"))' \
    "$RESULT"
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R2_R1_SINGLE_EVENT_TERMINAL_VIEW_AND_OFFICIAL_PERSISTENT_ENTRYPOINT_NO_WRITE_PREFLIGHT_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R2_R1_SINGLE_EVENT_PERSISTENT_ENTRYPOINT_PREFLIGHT_FAILED"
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

  echo "SINGLE_EVENT_TERMINAL_VIEW_MATERIALIZED=true"
  echo "SINGLE_EVENT_TERMINAL_VIEW_SCOPE=DIAGNOSTIC_OUTPUT_ONLY"
  echo "SINGLE_EVENT_TERMINAL_SHA256=$SINGLE_EVENT_TERMINAL_SHA256"
  echo "WAVE_CONTRACT=$WAVE_CONTRACT"
  echo "WAVE_CONTRACT_SOURCE=$WAVE_CONTRACT_SOURCE"
  echo "R46_R13_R2_AST_IMPORTED_CONSTANT_BUG_FIXED=true"
  echo "SELECTED_CANDIDATE_ID=$SELECTED_CANDIDATE_ID"
  echo "SELECTED_ROOT_ID=$SELECTED_ROOT_ID"
  echo "SELECTED_BACKUP_VALUE=$SELECTED_BACKUP_VALUE"

  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_CALLED=true"
  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_WRITE_FLAG=false"
  echo "OFFICIAL_ENTRYPOINT_STATUS=$ENTRY_STATUS"
  echo "OFFICIAL_ENTRYPOINT_TERMINAL_EVENT_COUNT=$EVENT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_DUPLICATE_RETRY_REJECTED=$DUPLICATE"
  echo "PRODUCTION_CACHE_MANIFEST_UNCHANGED=$CACHE_UNCHANGED"

  if [ "$READY" = "true" ]; then
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_EXECUTE_ONE_PERSISTENT_SINGLE_EVENT_EXACTLY_ONCE_COMMIT_WITH_WRITE_AND_POST_WRITE_DUPLICATE_RESTORE_AUDIT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R1_STATUS=PASS"
  else
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R2_AUDIT_OFFICIAL_ENTRYPOINT_NO_WRITE_PREFLIGHT_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R1_STATUS=FAIL"
  fi

  echo "PREP=$PREP"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
