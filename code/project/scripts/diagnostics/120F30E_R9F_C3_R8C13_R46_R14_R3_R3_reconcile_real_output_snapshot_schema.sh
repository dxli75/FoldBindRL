#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R3_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_reconcile_real_output_snapshot_schema_${STAMP}"
REPORT="$OUT/r46_r14_r3_r3_reconciliation.json"
DETAILS="$OUT/r46_r14_r3_r3_details.txt"
REBUILT_NEW_PATHS="$OUT/json_paths.new.rebuilt.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_RUN="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R2_execute_same_tree_continuation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_RUNTIME="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_RUN:-}" ] && [ -d "$LATEST_RUN" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"

PRE="$LATEST_RUN/preflight.json"
POST="$LATEST_RUN/post_execution_audit.json"
BEFORE="$LATEST_RUN/json_paths.before.txt"
AFTER="$LATEST_RUN/json_paths.after.txt"
RUNTIME="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$PRE" "$POST" "$BEFORE" "$AFTER" "$RUNTIME" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

EXECUTION_FINGERPRINT="$(
  "$PYTHON" - "$PRE" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["execution_fingerprint"])
PY
)"
GUARD_FINAL="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$EXECUTION_FINGERPRINT/final.json"
[ -s "$GUARD_FINAL" ] || fail 2 "R46_R14_R3_EXECUTION_GUARD_FINAL_NOT_FOUND"

# Rebuild before/after JSON difference with Python set semantics. This avoids
# locale/order assumptions from `comm` and is read-only.
"$PYTHON" - "$BEFORE" "$AFTER" >"$REBUILT_NEW_PATHS" <<'PY'
import pathlib,sys
before={
    line.strip()
    for line in pathlib.Path(sys.argv[1]).read_text(
        encoding="utf-8",errors="ignore"
    ).splitlines()
    if line.strip()
}
after={
    line.strip()
    for line in pathlib.Path(sys.argv[2]).read_text(
        encoding="utf-8",errors="ignore"
    ).splitlines()
    if line.strip()
}
print("\n".join(sorted(after-before)))
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PRE" "$POST" "$RUNTIME" "$RUNNER" \
  "$GUARD_FINAL" "$REBUILT_NEW_PATHS" \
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
PRE=pathlib.Path(sys.argv[2]).resolve()
POST=pathlib.Path(sys.argv[3]).resolve()
RUNTIME=pathlib.Path(sys.argv[4]).resolve()
RUNNER=pathlib.Path(sys.argv[5]).resolve()
GUARD_FINAL=pathlib.Path(sys.argv[6]).resolve()
REBUILT_NEW_PATHS=pathlib.Path(sys.argv[7]).resolve()

SNAPSHOT_CONTRACT="packing-puct-tree-snapshot-v1"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for value in x.values():
            yield from walk(value)
    elif isinstance(x,list):
        for value in x:
            yield from walk(value)

def call_name(call):
    f=call.func
    if isinstance(f,ast.Name):
        return f.id
    if isinstance(f,ast.Attribute):
        parts=[]
        cur=f
        while isinstance(cur,ast.Attribute):
            parts.append(cur.attr)
            cur=cur.value
        if isinstance(cur,ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def event_ids(document:dict)->set[str]:
    value=document.get("applied_terminal_event_ids")
    if not isinstance(value,list):
        return set()
    return {str(x) for x in value}

def snapshot_root(document:dict):
    value=document.get("root_id")
    return None if value is None else str(value)

def is_content_addressed(path:pathlib.Path):
    return (
        not re.fullmatch(r"[0-9a-f]{64}",path.stem)
        or sha(path)==path.stem
    )

pre=obj(PRE)
post=obj(POST)
runtime=obj(RUNTIME)
guard=obj(GUARD_FINAL)

if int(post.get("runner_rc",-1))!=0:
    raise RuntimeError("real continuation runner did not return zero")
if int(post.get("execution_invocation_count",-1))!=1:
    raise RuntimeError("execution invocation count differs from exactly one")
if post.get("automatic_retry_allowed") is not False:
    raise RuntimeError("automatic retry guard differs")
if guard.get("automatic_retry_allowed") is not False:
    raise RuntimeError("guard automatic retry contract differs")

core_required=(
    "all_frozen_input_artifacts_unchanged",
    "candidate_ledger_after_not_less_than_before",
    "candidate_ledger_before_7",
    "candidate_ledger_reset_false",
    "continuation_result_unique",
    "every_root_visit_delta_32",
    "fresh_candidate_exclusion_verified",
    "gpu_binding_verified",
    "ledger_growth_equals_fresh_terminal_requests",
    "model_checkpoint_unchanged",
    "new_ledger_candidate_id_growth_matches_fresh_when_ids_available",
    "new_ledger_content_addressed",
    "new_ledger_contract_exact",
    "next_wave_index_exact",
    "old_ledger_ids_preserved",
    "physical_gpu_3",
    "preserved_native_backups_7",
    "preserved_terminal_events_7",
    "root_count_10",
    "runner_rc_zero",
    "same_run_q_visit_reuse_verified",
    "total_simulations_320",
    "visit_maps_cover_10",
)
core_checks={
    key:post.get("checks",{}).get(key) is True
    for key in core_required
}
if not all(core_checks.values()):
    raise RuntimeError(
        "real continuation core checks contain failures: "
        +json.dumps(
            {k:v for k,v in core_checks.items() if not v},
            sort_keys=True,
        )
    )

false_post_checks=sorted(
    key for key,value in post.get("checks",{}).items()
    if value is False
)
if false_post_checks != ["output_snapshot_list_unique"]:
    raise RuntimeError(
        "post-audit false-check set differs from schema-only failure: "
        +json.dumps(false_post_checks)
    )

details=post.get("details") or {}
result_path_value=details.get("continuation_result_path")
if not isinstance(result_path_value,str):
    raise RuntimeError("continuation_result_path absent")
result_path=pathlib.Path(result_path_value).resolve()
if not result_path.exists():
    raise RuntimeError(f"continuation result absent: {result_path}")
result=obj(result_path)
if sha(result_path)!=result_path.stem:
    raise RuntimeError("continuation result is not content-addressed")
if str(details.get("continuation_result_sha256"))!=result_path.stem:
    raise RuntimeError("post report/result SHA differs")

# Real search outcome.
fresh=int(details.get("fresh_terminal_request_count",-1))
ledger_before=int(details.get("candidate_ledger_issued_count_before",-1))
ledger_after=int(details.get("candidate_ledger_issued_count_after",-1))
if fresh!=0 or ledger_before!=7 or ledger_after!=7:
    raise RuntimeError(
        "real zero-terminal-yield ledger outcome differs: "
        +json.dumps({
            "fresh":fresh,
            "ledger_before":ledger_before,
            "ledger_after":ledger_after,
        })
    )

# Production runner source ordering proves audit_wave_reuse ran after real
# search and before persistence. runner_rc=0 means that call did not raise.
source=RUNNER.read_text(encoding="utf-8",errors="ignore")
tree=ast.parse(source)
main=next(
    (
        node for node in tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="main"
    ),
    None,
)
if main is None:
    raise RuntimeError("runner main() absent")

call_lines=defaultdict(list)
for call in ast.walk(main):
    if not isinstance(call,ast.Call):
        continue
    name=call_name(call).split(".")[-1]
    if name in {
        "execute_resumable_search_wave",
        "audit_wave_reuse",
        "write_interleaved_wave_artifacts",
    }:
        call_lines[name].append(call.lineno)

for name in (
    "execute_resumable_search_wave",
    "audit_wave_reuse",
    "write_interleaved_wave_artifacts",
):
    if len(call_lines[name])!=1:
        raise RuntimeError(f"runner {name} call count={len(call_lines[name])}")

execute_line=call_lines["execute_resumable_search_wave"][0]
audit_line=call_lines["audit_wave_reuse"][0]
write_line=call_lines["write_interleaved_wave_artifacts"][0]
production_audit_order_exact=execute_line<audit_line<write_line
if not production_audit_order_exact:
    raise RuntimeError(
        "production search/audit/write ordering differs: "
        +json.dumps(dict(call_lines),sort_keys=True)
    )

# Rebuilt path set is evidence only, not the sole snapshot locator.
rebuilt_new_paths=[
    pathlib.Path(line.strip()).resolve()
    for line in REBUILT_NEW_PATHS.read_text(
        encoding="utf-8",errors="ignore"
    ).splitlines()
    if line.strip()
]

start_ns=int(guard.get("start_time_ns",0))
end_ns=int(guard.get("end_time_ns",0))
if not (start_ns>0 and end_ns>=start_ns):
    raise RuntimeError("guard execution time window is invalid")

root_ids=set(pre["input_snapshots"])
if len(root_ids)!=10:
    raise RuntimeError(f"preflight root count={len(root_ids)}")

input_sha_by_root={
    root:str(row["sha256"])
    for root,row in pre["input_snapshots"].items()
}
input_events_by_root={
    root:set(row["applied_terminal_event_ids"])
    for root,row in pre["input_snapshots"].items()
}

# Gather snapshot references directly/indirectly from continuation result.
direct_reference_paths=set()
direct_reference_shas=set()
embedded_snapshots=[]

for row in walk(result):
    if not isinstance(row,dict):
        continue

    if (
        row.get("contract")==SNAPSHOT_CONTRACT
        and snapshot_root(row) in root_ids
    ):
        embedded_snapshots.append(row)

    root=snapshot_root(row)
    if root in root_ids:
        cache_path=row.get("cache_path")
        if isinstance(cache_path,str):
            p=pathlib.Path(cache_path)
            if p.is_absolute() and p.exists():
                direct_reference_paths.add(p.resolve())
        for key in (
            "artifact_sha256",
            "tree_snapshot_sha256",
            "snapshot_sha256",
        ):
            value=row.get(key)
            if isinstance(value,str) and re.fullmatch(r"[0-9a-f]{64}",value):
                direct_reference_shas.add(value)

# Any absolute JSON path string inside the result is also an explicit
# persistence reference; retain only actual snapshot documents later.
for row in walk(result):
    if not isinstance(row,dict):
        continue
    for value in row.values():
        if not isinstance(value,str) or not value.startswith("/"):
            continue
        p=pathlib.Path(value)
        if p.suffix==".json" and p.exists():
            direct_reference_paths.add(p.resolve())

# Resolve direct SHA references inside the canonical snapshot cache first.
snapshot_cache=P/"cache"/"interleaved_mcts_tree_snapshots"
for value in sorted(direct_reference_shas):
    p=snapshot_cache/f"{value}.json"
    if p.exists():
        direct_reference_paths.add(p.resolve())

# Scan execution-window snapshot writes. Include a 2-second filesystem mtime
# tolerance, but exclude all known input snapshot SHAs.
window_lo=max(0,start_ns-2_000_000_000)
window_hi=end_ns+2_000_000_000
recent_snapshot_paths=set()
for root in (P/"cache",P/"outputs"):
    if not root.exists():
        continue
    for path in root.rglob("*.json"):
        try:
            stat=path.stat()
        except FileNotFoundError:
            continue
        if not (window_lo<=stat.st_mtime_ns<=window_hi):
            continue
        try:
            document=obj(path)
        except Exception:
            continue
        if document.get("contract")!=SNAPSHOT_CONTRACT:
            continue
        root_id=snapshot_root(document)
        if root_id not in root_ids:
            continue
        path=path.resolve()
        if sha(path)==input_sha_by_root[root_id]:
            continue
        recent_snapshot_paths.add(path)

# Validate explicit paths as snapshots and merge evidence.
explicit_snapshot_paths=set()
for path in direct_reference_paths:
    try:
        document=obj(path)
    except Exception:
        continue
    if (
        document.get("contract")==SNAPSHOT_CONTRACT
        and snapshot_root(document) in root_ids
    ):
        if sha(path)!=input_sha_by_root[snapshot_root(document)]:
            explicit_snapshot_paths.add(path)

candidate_paths=explicit_snapshot_paths|recent_snapshot_paths

# Also include rebuilt-new-path snapshots (the Python set-difference replacement
# for the failed locale-sensitive `comm`).
rebuilt_snapshot_paths=set()
for path in rebuilt_new_paths:
    if not path.exists():
        continue
    try:
        document=obj(path)
    except Exception:
        continue
    if (
        document.get("contract")==SNAPSHOT_CONTRACT
        and snapshot_root(document) in root_ids
    ):
        if sha(path)!=input_sha_by_root[snapshot_root(document)]:
            rebuilt_snapshot_paths.add(path)
candidate_paths |= rebuilt_snapshot_paths

by_root=defaultdict(dict)
for path in sorted(candidate_paths):
    document=obj(path)
    root=snapshot_root(document)
    digest=sha(path)
    by_root[root][digest]={
        "path":str(path),
        "sha256":digest,
        "document":document,
        "explicit_reference":path in explicit_snapshot_paths,
        "execution_window":path in recent_snapshot_paths,
        "rebuilt_new_path":path in rebuilt_snapshot_paths,
        "content_addressed_exact":is_content_addressed(path),
    }

# Embedded documents can supplement path evidence if a serializer embeds full
# snapshots instead of writing references.
embedded_by_root=defaultdict(list)
for document in embedded_snapshots:
    root=snapshot_root(document)
    embedded_by_root[root].append(document)

selected={}
selection_errors={}
for root in sorted(root_ids):
    candidates=list(by_root[root].values())

    # Prefer exact content-addressed snapshots written during this execution.
    preferred=[
        row for row in candidates
        if row["execution_window"] and row["content_addressed_exact"]
    ]
    if len(preferred)==1:
        selected[root]=preferred[0]
        continue

    # Then prefer a unique explicit persistence reference from the result.
    explicit=[
        row for row in candidates
        if row["explicit_reference"] and row["content_addressed_exact"]
    ]
    if len(explicit)==1:
        selected[root]=explicit[0]
        continue

    # Then a unique rebuilt-new-path snapshot.
    rebuilt=[
        row for row in candidates
        if row["rebuilt_new_path"] and row["content_addressed_exact"]
    ]
    if len(rebuilt)==1:
        selected[root]=rebuilt[0]
        continue

    selection_errors[root]={
        "candidate_count":len(candidates),
        "preferred_count":len(preferred),
        "explicit_count":len(explicit),
        "rebuilt_count":len(rebuilt),
        "candidate_shas":sorted(row["sha256"] for row in candidates),
        "embedded_count":len(embedded_by_root[root]),
    }

output_snapshot_set_exact=(len(selected)==10 and not selection_errors)

per_root_event_guard={}
per_root_content_addressed={}
for root,row in selected.items():
    document=row["document"]
    events=event_ids(document)
    per_root_event_guard[root]=(events==input_events_by_root[root])
    per_root_content_addressed[root]=row["content_addressed_exact"]

output_event_union=set()
for root,row in selected.items():
    output_event_union.update(event_ids(row["document"]))

snapshot_checks={
    "output_snapshot_set_exact_10":output_snapshot_set_exact,
    "all_output_snapshots_content_addressed":
        len(per_root_content_addressed)==10
        and all(per_root_content_addressed.values()),
    "all_input_event_guards_preserved":
        len(per_root_event_guard)==10
        and all(per_root_event_guard.values()),
    "output_event_union_exact_7":
        output_event_union==set(pre["input_applied_terminal_event_ids"]),
}

# If the snapshot set still cannot be uniquely selected, preserve full evidence
# and fail closed; no execution is repeated.
schema_reconciled=all(snapshot_checks.values())

result_schema_summary={
    "top_level_keys":sorted(result),
    "wave_artifact_type":
        type(result.get("wave_artifact")).__name__,
    "terminal_yield_status":result.get("terminal_yield_status"),
    "next_stage":result.get("next_stage"),
    "fresh_terminal_request_count":
        result.get("fresh_terminal_request_count"),
    "candidate_ledger_issued_count_before":
        result.get("candidate_ledger_issued_count_before"),
    "candidate_ledger_issued_count_after":
        result.get("candidate_ledger_issued_count_after"),
}

checks={
    "real_runner_rc_zero":True,
    "core_real_search_checks_all_true":all(core_checks.values()),
    "post_failure_schema_only":
        false_post_checks==["output_snapshot_list_unique"],
    "production_audit_wave_reuse_executed_before_write":
        production_audit_order_exact,
    "total_simulations_320":
        post["checks"]["total_simulations_320"] is True,
    "every_root_visit_delta_32":
        post["checks"]["every_root_visit_delta_32"] is True,
    "preserved_terminal_events_7":
        post["checks"]["preserved_terminal_events_7"] is True,
    "preserved_native_backups_7":
        post["checks"]["preserved_native_backups_7"] is True,
    "candidate_ledger_unchanged_for_zero_fresh":
        fresh==0 and ledger_before==7 and ledger_after==7,
    "fresh_candidate_exclusion_verified":
        post["checks"]["fresh_candidate_exclusion_verified"] is True,
    "same_run_q_visit_reuse_verified":
        post["checks"]["same_run_q_visit_reuse_verified"] is True,
    "model_checkpoint_unchanged":
        post["checks"]["model_checkpoint_unchanged"] is True,
    "output_snapshot_schema_reconciled":schema_reconciled,
    **snapshot_checks,
}

reconciliation_pass=all(checks.values())

report={
    "contract":"r46-r14-r3-r3-real-output-snapshot-schema-reconciliation-v1",
    "audit_mode":"READ_ONLY_REAL_EXECUTION_ARTIFACT_RECONCILIATION_NO_GPU_NO_SEARCH_NO_WRITE",
    "classification":
        (
            "REAL_SAME_TREE_SEARCH_SUCCEEDED_POST_AUDITOR_SCHEMA_RECONCILED"
            if reconciliation_pass
            else "REAL_SEARCH_CORE_SUCCEEDED_OUTPUT_SNAPSHOT_SCHEMA_STILL_UNRESOLVED"
        ),
    "execution_fingerprint":pre["execution_fingerprint"],
    "guard_status":guard.get("status"),
    "runner_rc":post["runner_rc"],
    "core_required_checks":core_checks,
    "false_post_checks":false_post_checks,
    "continuation_result_path":str(result_path),
    "continuation_result_sha256":result_path.stem,
    "result_schema_summary":result_schema_summary,
    "runner_call_lines":{
        "execute_resumable_search_wave":execute_line,
        "audit_wave_reuse":audit_line,
        "write_interleaved_wave_artifacts":write_line,
    },
    "production_audit_order_exact":production_audit_order_exact,
    "rebuilt_new_json_path_count":len(rebuilt_new_paths),
    "rebuilt_new_json_paths":[str(x) for x in rebuilt_new_paths],
    "explicit_snapshot_path_count":len(explicit_snapshot_paths),
    "execution_window_snapshot_path_count":len(recent_snapshot_paths),
    "rebuilt_new_snapshot_path_count":len(rebuilt_snapshot_paths),
    "candidate_snapshot_roots":{
        root:{
            digest:{
                key:value
                for key,value in row.items()
                if key!="document"
            }
            for digest,row in values.items()
        }
        for root,values in by_root.items()
    },
    "selected_output_snapshots":{
        root:{
            key:value
            for key,value in row.items()
            if key!="document"
        }
        for root,row in selected.items()
    },
    "selection_errors":selection_errors,
    "per_root_event_guard":per_root_event_guard,
    "snapshot_checks":snapshot_checks,
    "checks":checks,
    "fresh_terminal_request_count":fresh,
    "candidate_ledger_issued_count_before":ledger_before,
    "candidate_ledger_issued_count_after":ledger_after,
    "reconciliation_pass":reconciliation_pass,
    "automatic_retry_allowed":False,
    "execution_invocation_count":1,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed_in_this_audit":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("RECONCILIATION_PASS="+str(bool(d["reconciliation_pass"])).lower())
print("RUNNER_RC="+str(d["runner_rc"]))
print("FALSE_POST_CHECKS="+",".join(d["false_post_checks"]))
print("EXECUTION_INVOCATION_COUNT="+str(d["execution_invocation_count"]))
print("AUTOMATIC_RETRY_ALLOWED="+str(bool(d["automatic_retry_allowed"])).lower())
print("CONTINUATION_RESULT_PATH="+d["continuation_result_path"])
print("CONTINUATION_RESULT_SHA256="+d["continuation_result_sha256"])
print(
    "FRESH_TERMINAL_REQUEST_COUNT="
    +str(d["fresh_terminal_request_count"])
)
print(
    "CANDIDATE_LEDGER_ISSUED_COUNT_BEFORE="
    +str(d["candidate_ledger_issued_count_before"])
)
print(
    "CANDIDATE_LEDGER_ISSUED_COUNT_AFTER="
    +str(d["candidate_ledger_issued_count_after"])
)
schema=d["result_schema_summary"]
print("TERMINAL_YIELD_STATUS="+str(schema.get("terminal_yield_status")))
print("RESULT_NEXT_STAGE="+str(schema.get("next_stage")))
print(
    "REBUILT_NEW_JSON_PATH_COUNT="
    +str(d["rebuilt_new_json_path_count"])
)
print(
    "EXPLICIT_SNAPSHOT_PATH_COUNT="
    +str(d["explicit_snapshot_path_count"])
)
print(
    "EXECUTION_WINDOW_SNAPSHOT_PATH_COUNT="
    +str(d["execution_window_snapshot_path_count"])
)
print(
    "REBUILT_NEW_SNAPSHOT_PATH_COUNT="
    +str(d["rebuilt_new_snapshot_path_count"])
)
print(
    "SELECTED_OUTPUT_SNAPSHOT_COUNT="
    +str(len(d["selected_output_snapshots"]))
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
for root,row in sorted(d["selected_output_snapshots"].items()):
    print(
        "OUTPUT_SNAPSHOT "
        f"root_id={root} "
        f"sha={row['sha256']} "
        f"explicit={str(bool(row['explicit_reference'])).lower()} "
        f"execution_window={str(bool(row['execution_window'])).lower()} "
        f"rebuilt_new={str(bool(row['rebuilt_new_path'])).lower()}"
    )
for root,row in sorted(d["selection_errors"].items()):
    print(
        "SNAPSHOT_SELECTION_ERROR "
        f"root_id={root} "
        f"candidate_count={row['candidate_count']} "
        f"preferred_count={row['preferred_count']} "
        f"explicit_count={row['explicit_count']} "
        f"rebuilt_count={row['rebuilt_count']} "
        f"embedded_count={row['embedded_count']}"
    )
PY

PASS="$(
  grep '^RECONCILIATION_PASS=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$PASS" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R3_R3_REAL_SAME_TREE_SEARCH_SUCCESS_POST_AUDITOR_SCHEMA_RECONCILED"
  else
    echo "CLASSIFICATION=R46_R14_R3_R3_REAL_SEARCH_CORE_SUCCESS_OUTPUT_SNAPSHOT_SCHEMA_STILL_UNRESOLVED"
  fi

  echo "AUDIT_MODE=READ_ONLY_REAL_EXECUTION_ARTIFACT_RECONCILIATION_NO_GPU_NO_SEARCH_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED_IN_THIS_AUDIT=false"
  echo "EXECUTION_INVOCATION_COUNT=1"
  echo "AUTOMATIC_RETRY_ALLOWED=false"
  echo "COMM_PATH_DIFF_REBUILT_WITH_PYTHON_SET_SEMANTICS=true"

  grep -E \
'^(RECONCILIATION_PASS|RUNNER_RC|FALSE_POST_CHECKS|CONTINUATION_RESULT_PATH|CONTINUATION_RESULT_SHA256|FRESH_TERMINAL_REQUEST_COUNT|CANDIDATE_LEDGER_ISSUED_COUNT_BEFORE|CANDIDATE_LEDGER_ISSUED_COUNT_AFTER|TERMINAL_YIELD_STATUS|RESULT_NEXT_STAGE|REBUILT_NEW_JSON_PATH_COUNT|EXPLICIT_SNAPSHOT_PATH_COUNT|EXECUTION_WINDOW_SNAPSHOT_PATH_COUNT|REBUILT_NEW_SNAPSHOT_PATH_COUNT|SELECTED_OUTPUT_SNAPSHOT_COUNT|CHECK |OUTPUT_SNAPSHOT|SNAPSHOT_SELECTION_ERROR)' \
    "$DETAILS" || true

  if [ "$PASS" = "true" ]; then
    echo "R46_R14_REAL_WAVE_REUSE_AUDIT_PASS=true"
    echo "R46_R14_FRESH_TERMINAL_REQUEST_COUNT=0"
    echo "NEXT=R46_R14_R4_FOLLOW_REAL_RESULT_NEXT_STAGE_FOR_ZERO_TERMINAL_YIELD_WITHOUT_REEXECUTING_R14_R3"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R3_STATUS=PASS"
  else
    echo "R46_R14_REAL_WAVE_REUSE_AUDIT_PASS=PARTIAL_CORE_PASS"
    echo "NEXT=R46_R14_R3_R3_R1_READ_ONLY_INSPECT_REAL_CONTINUATION_WAVE_ARTIFACT_SCHEMA"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R3_STATUS=FAIL_NO_REEXECUTION"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REBUILT_NEW_PATHS=$REBUILT_NEW_PATHS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$PASS" = "true" ]
