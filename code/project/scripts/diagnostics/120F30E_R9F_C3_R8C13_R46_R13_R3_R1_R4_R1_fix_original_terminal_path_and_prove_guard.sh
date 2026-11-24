#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_prove_exact_persisted_duplicate_guard_${STAMP}"
REPORT="$OUT/r46_r13_r3_r1_r4_exact_guard.json"
DETAILS="$OUT/r46_r13_r3_r1_r4_exact_guard.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_IDENTITY="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R3_R2_audit_persisted_guard_and_event_construction_*/r46_r13_r3_r1_r3_event_guard.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_first_persistent_single_event_write_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_REMAINING="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_cross_run_duplicate_and_remaining_four_route_*/r46_r13_r3_r1_result.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R12="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R12_original_provenance_backed_pair_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_IDENTITY" ] || fail 2 "R46_R13_R3_R1_R3_R2_REPORT_NOT_FOUND"
[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_REMAINING" ] || fail 2 "R46_R13_R3_R1_REMAINING_ROUTE_RESULT_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"

R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
R12_PREP="$LATEST_R12/preflight_inputs.json"
[ -s "$R3_POST" ] || fail 2 "R46_R13_R3_POST_WRITE_AUDIT_NOT_FOUND"
[ -s "$R12_PREP" ] || fail 2 "R46_R13_R2_R12_PREP_NOT_FOUND"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$LATEST_IDENTITY" "$R3_POST" "$LATEST_REMAINING" "$R12_PREP" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import copy
import importlib
import inspect
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
IDENTITY=pathlib.Path(sys.argv[2]).resolve()
R3_POST=pathlib.Path(sys.argv[3]).resolve()
REMAINING=pathlib.Path(sys.argv[4]).resolve()
R12_PREP=pathlib.Path(sys.argv[5]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

identity=obj(IDENTITY)
r3=obj(R3_POST)
remaining=obj(REMAINING)
r12=obj(R12_PREP)

if identity.get("classification") != \
   "REMATERIALIZED_TERMINAL_CREATES_DISTINCT_EVENT_ID_PERSISTED_GUARD_IS_IDENTITY_EXACT":
    raise RuntimeError(
        "R3_R1_R3_R2 identity classification differs: "
        +str(identity.get("classification"))
    )
if not identity.get("builder_original_matches_persisted"):
    raise RuntimeError("original command event_id does not match persisted event")
if identity.get("builder_duplicate_matches_persisted"):
    raise RuntimeError("rematerialized duplicate unexpectedly matches persisted event")
if not identity.get("event_identity_drift"):
    raise RuntimeError("event identity drift not proven")
if not identity.get("terminal_sha_in_builder"):
    raise RuntimeError("terminal SHA participation in event identity not proven")

if not remaining.get("remaining_four_no_write_ready"):
    raise RuntimeError("remaining-four official no-write route is not ready")
if not remaining.get("production_cache_manifest_unchanged"):
    raise RuntimeError("remaining-four no-write probe changed production cache")

persisted_event_id=str(identity["persisted_event_id"])
snapshot_path=pathlib.Path(r3["selected_output_snapshot_path"]).resolve()
receipt_path=pathlib.Path(r3["receipt_path"]).resolve()

# R3_R1_R3_R2 intentionally persisted only the original terminal SHA in its
# report. The authoritative exact terminal PATH is the R12 preflight input that
# was actually used for the successful first persistent write.
original_terminal_value=(
    r12.get("single_event_terminal")
    or r12.get("single_event_terminal_path")
)
if not original_terminal_value:
    raise RuntimeError("R12 exact single-event terminal path absent")
original_terminal_path=pathlib.Path(original_terminal_value).resolve()

expected_original_terminal_sha=str(identity["original_terminal_sha256"])
if original_terminal_path.stem != expected_original_terminal_sha:
    raise RuntimeError(
        "R12 original terminal path/SHA differs from identity audit: "
        f"path_sha={original_terminal_path.stem} "
        f"identity_sha={expected_original_terminal_sha}"
    )

for path in (snapshot_path,receipt_path,original_terminal_path):
    if not path.exists():
        raise RuntimeError(f"required artifact missing: {path}")

snapshot=obj(snapshot_path)
receipt=obj(receipt_path)
terminal=obj(original_terminal_path)

applied_ids=[str(x) for x in (snapshot.get("applied_terminal_event_ids") or [])]
if persisted_event_id not in applied_ids:
    raise RuntimeError("persisted event absent from snapshot applied_terminal_event_ids")

receipt_event_ids=[str(x) for x in (receipt.get("event_ids") or [])]
if receipt_event_ids != [persisted_event_id]:
    raise RuntimeError(
        f"receipt event_ids differ: {receipt_event_ids}"
    )

# Reconstruct the exact production command using the ORIGINAL terminal artifact
# and its ORIGINAL content-addressed SHA. This must reproduce the persisted ID.
builder_mod=importlib.import_module("foldbindrl.mcts.interleaved_native_backup_commit")
builder=getattr(builder_mod,"commands_from_terminal_evaluations")
commands=builder(
    terminal,
    terminal_evaluation_sha256=original_terminal_path.stem,
)
if isinstance(commands,tuple):
    command_list=list(commands)
elif isinstance(commands,list):
    command_list=list(commands)
else:
    command_list=[commands]
if len(command_list)!=1:
    raise RuntimeError(f"exact command count={len(command_list)}")
command=command_list[0]

def command_dict(command:Any)->dict:
    if hasattr(command,"to_dict") and callable(command.to_dict):
        d=command.to_dict()
        if isinstance(d,dict):
            return d
    if hasattr(command,"__dict__"):
        return dict(command.__dict__)
    if isinstance(command,dict):
        return dict(command)
    raise RuntimeError(f"unsupported command type: {type(command)}")

cmd=command_dict(command)
event=cmd.get("event")
if not isinstance(event,dict):
    raise RuntimeError(f"command event mapping absent: {cmd}")
exact_event_id=str(event.get("event_id"))
if exact_event_id != persisted_event_id:
    raise RuntimeError(
        f"exact reconstructed event differs: {exact_event_id} != {persisted_event_id}"
    )

# Production guard functions.
multi=importlib.import_module("foldbindrl.mcts.multi_root_native_terminal")
micro=importlib.import_module("foldbindrl.mcts.native_terminal_microbatch")
snapshot_mod=importlib.import_module("foldbindrl.mcts.packing_puct_tree_snapshot")

preflight=getattr(multi,"_preflight_group")
apply_multi=getattr(multi,"apply_native_terminal_microbatch")
apply_single=getattr(micro,"apply_native_terminal_microbatch")
restore_tree=getattr(snapshot_mod,"restore_tree")

preflight_source=inspect.getsource(preflight)
apply_multi_source=inspect.getsource(apply_multi)
apply_single_source=inspect.getsource(apply_single)
restore_source=inspect.getsource(restore_tree)

# Static semantics: restored snapshots must carry applied_terminal_event_ids, and
# both lower-level preflight/apply surfaces must consult them.
static_checks={
    "snapshot_contains_exact_event":
        persisted_event_id in applied_ids,
    "restore_mentions_applied_terminal_event_ids":
        "applied_terminal_event_ids" in restore_source,
    "preflight_mentions_applied_terminal_event_ids":
        "applied_terminal_event_ids" in preflight_source,
    "preflight_mentions_event_id":
        "event_id" in preflight_source,
    "preflight_has_duplicate_semantics":
        any(tok in preflight_source.lower() for tok in ("duplicate","already","applied")),
    "multi_apply_mentions_applied_terminal_event_ids":
        "applied_terminal_event_ids" in apply_multi_source,
    "single_apply_mentions_applied_terminal_event_ids":
        "applied_terminal_event_ids" in apply_single_source,
}
if not all(static_checks.values()):
    raise RuntimeError(
        "lower-level duplicate guard static semantics incomplete: "
        +json.dumps(static_checks,sort_keys=True)
    )

# Use the exact persisted guard state against the ACTUAL production preflight
# function. We intentionally use a minimal read-only proxy: a duplicate event
# must be rejected from applied_terminal_event_ids before any mutation-specific
# tree API is required. Any access beyond the explicitly persisted guard
# surface fails closed.
class ExactGuardTreeProxy:
    def __init__(self, *, applied_terminal_event_ids, root_id):
        self.applied_terminal_event_ids=set(applied_terminal_event_ids)
        self.root_id=root_id
        self.accessed=[]

    def __getattribute__(self,name):
        if name in {
            "applied_terminal_event_ids","root_id","accessed",
            "__class__","__dict__","__getattribute__"
        }:
            if name not in {"accessed","__class__","__dict__","__getattribute__"}:
                object.__getattribute__(self,"accessed").append(name)
            return object.__getattribute__(self,name)
        object.__getattribute__(self,"accessed").append(name)
        raise RuntimeError(
            "GUARD_PROXY_UNEXPECTED_TREE_ACCESS:"+str(name)
        )

selected_root=str(r3["selected_root_id"])
proxy=ExactGuardTreeProxy(
    applied_terminal_event_ids=applied_ids,
    root_id=selected_root,
)

def run_guard(fn,name):
    before=set(proxy.applied_terminal_event_ids)
    try:
        result=fn(proxy,[command])
    except Exception as exc:
        after=set(proxy.applied_terminal_event_ids)
        return {
            "name":name,
            "raised":True,
            "exception_type":type(exc).__name__,
            "exception_message":str(exc),
            "guard_state_unchanged":before==after,
            "unexpected_proxy_access":
                "GUARD_PROXY_UNEXPECTED_TREE_ACCESS:" in str(exc),
            "returned":None,
        }
    else:
        after=set(proxy.applied_terminal_event_ids)
        return {
            "name":name,
            "raised":False,
            "exception_type":None,
            "exception_message":None,
            "guard_state_unchanged":before==after,
            "unexpected_proxy_access":False,
            "returned":repr(result),
        }

preflight_result=run_guard(preflight,"multi_root._preflight_group")

# Only run apply surfaces if preflight already proves exact duplicate rejection;
# they should reject through the same preflight path before any mutation.
duplicate_tokens=("duplicate","already","applied")
def is_duplicate_rejection(row):
    msg=(row.get("exception_message") or "").lower()
    return (
        row.get("raised") is True
        and row.get("unexpected_proxy_access") is False
        and any(tok in msg for tok in duplicate_tokens)
        and row.get("guard_state_unchanged") is True
    )

preflight_duplicate_rejected=is_duplicate_rejection(preflight_result)

multi_apply_result=None
single_apply_result=None
if preflight_duplicate_rejected:
    proxy.accessed.clear()
    multi_apply_result=run_guard(apply_multi,"multi_root.apply_native_terminal_microbatch")
    proxy.accessed.clear()
    single_apply_result=run_guard(apply_single,"native_terminal_microbatch.apply_native_terminal_microbatch")

multi_apply_duplicate_rejected=(
    is_duplicate_rejection(multi_apply_result)
    if isinstance(multi_apply_result,dict) else False
)
single_apply_duplicate_rejected=(
    is_duplicate_rejection(single_apply_result)
    if isinstance(single_apply_result,dict) else False
)

# Ensure these in-memory guard calls did not touch persisted files.
snapshot_still_event=(
    persisted_event_id in [
        str(x) for x in (obj(snapshot_path).get("applied_terminal_event_ids") or [])
    ]
)
receipt_still_event=(
    [str(x) for x in (obj(receipt_path).get("event_ids") or [])]
    == [persisted_event_id]
)

exact_guard_proven=(
    all(static_checks.values())
    and exact_event_id==persisted_event_id
    and preflight_duplicate_rejected
    and multi_apply_duplicate_rejected
    and single_apply_duplicate_rejected
    and snapshot_still_event
    and receipt_still_event
)

report={
    "contract":"r46-r13-r3-r1-r4-exact-persisted-event-guard-proof-v1",
    "audit_mode":"IN_MEMORY_PRODUCTION_GUARD_NO_PERSISTENT_WRITE",
    "persisted_event_id":persisted_event_id,
    "original_terminal_path":str(original_terminal_path),
    "original_terminal_sha256":original_terminal_path.stem,
    "original_terminal_path_resolved_from":"R46_R13_R2_R12_PREFLIGHT_INPUT",
    "reconstructed_exact_event_id":exact_event_id,
    "exact_event_identity_matches":exact_event_id==persisted_event_id,
    "persisted_snapshot":str(snapshot_path),
    "persisted_snapshot_sha256":snapshot_path.stem,
    "persisted_receipt":str(receipt_path),
    "persisted_receipt_sha256":receipt_path.stem,
    "snapshot_applied_terminal_event_ids":applied_ids,
    "static_checks":static_checks,
    "preflight_result":preflight_result,
    "preflight_duplicate_rejected":preflight_duplicate_rejected,
    "multi_apply_result":multi_apply_result,
    "multi_apply_duplicate_rejected":multi_apply_duplicate_rejected,
    "single_apply_result":single_apply_result,
    "single_apply_duplicate_rejected":single_apply_duplicate_rejected,
    "proxy_accessed_attributes":list(proxy.accessed),
    "persisted_snapshot_guard_unchanged":snapshot_still_event,
    "persisted_receipt_identity_unchanged":receipt_still_event,
    "remaining_four_no_write_ready":
        bool(remaining.get("remaining_four_no_write_ready")),
    "remaining_four_status":
        (remaining.get("remaining_probe_result") or {}).get("status"),
    "remaining_four_terminal_event_count":
        (remaining.get("remaining_probe_result") or {}).get("terminal_event_count"),
    "remaining_four_updated_root_count":
        (remaining.get("remaining_probe_result") or {}).get("updated_root_count"),
    "production_cache_manifest_unchanged_from_remaining_probe":
        bool(remaining.get("production_cache_manifest_unchanged")),
    "exact_persisted_duplicate_guard_proven":exact_guard_proven,
    "source_modified":False,
    "cache_modified":False,
    "tree_modified":False,
    "ledger_modified":False,
    "native_backup_executed":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("PERSISTED_EVENT_ID="+d["persisted_event_id"])
print("ORIGINAL_TERMINAL_SHA256="+d["original_terminal_sha256"])
print("ORIGINAL_TERMINAL_PATH="+d["original_terminal_path"])
print("ORIGINAL_TERMINAL_PATH_RESOLVED_FROM="+d["original_terminal_path_resolved_from"])
print("RECONSTRUCTED_EXACT_EVENT_ID="+d["reconstructed_exact_event_id"])
print(
    "EXACT_EVENT_IDENTITY_MATCHES="
    +str(bool(d["exact_event_identity_matches"])).lower()
)
print(
    "PREFLIGHT_DUPLICATE_REJECTED="
    +str(bool(d["preflight_duplicate_rejected"])).lower()
)
print(
    "MULTI_APPLY_DUPLICATE_REJECTED="
    +str(bool(d["multi_apply_duplicate_rejected"])).lower()
)
print(
    "SINGLE_APPLY_DUPLICATE_REJECTED="
    +str(bool(d["single_apply_duplicate_rejected"])).lower()
)
print(
    "PERSISTED_SNAPSHOT_GUARD_UNCHANGED="
    +str(bool(d["persisted_snapshot_guard_unchanged"])).lower()
)
print(
    "PERSISTED_RECEIPT_IDENTITY_UNCHANGED="
    +str(bool(d["persisted_receipt_identity_unchanged"])).lower()
)
print(
    "REMAINING_FOUR_NO_WRITE_READY="
    +str(bool(d["remaining_four_no_write_ready"])).lower()
)
print("REMAINING_FOUR_STATUS="+str(d["remaining_four_status"]))
print(
    "REMAINING_FOUR_TERMINAL_EVENT_COUNT="
    +str(d["remaining_four_terminal_event_count"])
)
print(
    "REMAINING_FOUR_UPDATED_ROOT_COUNT="
    +str(d["remaining_four_updated_root_count"])
)
print(
    "EXACT_PERSISTED_DUPLICATE_GUARD_PROVEN="
    +str(bool(d["exact_persisted_duplicate_guard_proven"])).lower()
)

for key,value in sorted(d["static_checks"].items()):
    print("STATIC_CHECK %s=%s"%(key,str(bool(value)).lower()))

for key in ("preflight_result","multi_apply_result","single_apply_result"):
    row=d.get(key)
    if not isinstance(row,dict):
        continue
    print(
        "GUARD_RESULT "
        f"name={row['name']} "
        f"raised={str(bool(row['raised'])).lower()} "
        f"type={row.get('exception_type')} "
        f"message={json.dumps(row.get('exception_message'))} "
        f"state_unchanged={str(bool(row.get('guard_state_unchanged'))).lower()} "
        f"unexpected_proxy_access={str(bool(row.get('unexpected_proxy_access'))).lower()}"
    )
PY

PROVEN="$(
  grep '^EXACT_PERSISTED_DUPLICATE_GUARD_PROVEN=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
REM_READY="$(
  grep '^REMAINING_FOUR_NO_WRITE_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  if [ "$PROVEN" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R3_R1_R4_R1_EXACT_PERSISTED_EVENT_DUPLICATE_GUARD_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R3_R1_R4_R1_EXACT_PERSISTED_EVENT_DUPLICATE_GUARD_NOT_FULLY_PROVEN"
  fi

  echo "AUDIT_MODE=IN_MEMORY_PRODUCTION_GUARD_NO_PERSISTENT_WRITE"
  echo "R46_R13_R3_R1_R4_ORIGINAL_TERMINAL_PATH_SOURCE_FIXED=true"
  echo "ORIGINAL_TERMINAL_PATH_AUTHORITY=R46_R13_R2_R12_PREFLIGHT_INPUT"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(PERSISTED_EVENT_ID|ORIGINAL_TERMINAL_SHA256|ORIGINAL_TERMINAL_PATH|ORIGINAL_TERMINAL_PATH_RESOLVED_FROM|RECONSTRUCTED_EXACT_EVENT_ID|EXACT_EVENT_IDENTITY_MATCHES|PREFLIGHT_DUPLICATE_REJECTED|MULTI_APPLY_DUPLICATE_REJECTED|SINGLE_APPLY_DUPLICATE_REJECTED|PERSISTED_SNAPSHOT_GUARD_UNCHANGED|PERSISTED_RECEIPT_IDENTITY_UNCHANGED|REMAINING_FOUR_NO_WRITE_READY|REMAINING_FOUR_STATUS|REMAINING_FOUR_TERMINAL_EVENT_COUNT|REMAINING_FOUR_UPDATED_ROOT_COUNT|EXACT_PERSISTED_DUPLICATE_GUARD_PROVEN|STATIC_CHECK|GUARD_RESULT)' \
    "$DETAILS" || true

  if [ "$PROVEN" = "true" ] && [ "$REM_READY" = "true" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_R3_R2_EXECUTE_REMAINING_FOUR_EVENTS_PERSISTENT_EXACTLY_ONCE_WRITE_ON_CONTINUATION_WAVE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R1_STATUS=PASS"
  else
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R4_R1_READ_ONLY_AUDIT_LOWER_LEVEL_GUARD_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R1_STATUS=FAIL"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$PROVEN" = "true" ] && [ "$REM_READY" = "true" ]
