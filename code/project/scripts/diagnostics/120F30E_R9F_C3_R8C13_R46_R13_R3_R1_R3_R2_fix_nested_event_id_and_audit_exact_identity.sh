#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R3_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_persisted_guard_and_event_construction_${STAMP}"
REPORT="$OUT/r46_r13_r3_r1_r3_event_guard.json"
DETAILS="$OUT/r46_r13_r3_r1_r3_event_guard.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R2="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R2_audit_duplicate_event_identity_*/r46_r13_r3_r1_r2_duplicate_identity.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_first_persistent_single_event_write_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_cross_run_duplicate_and_remaining_four_route_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R2" ] || fail 2 "R46_R13_R3_R1_R2_REPORT_NOT_FOUND"
[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R3R1:-}" ] && [ -d "$LATEST_R3R1" ] \
  || fail 2 "R46_R13_R3_R1_R1_R1_RUN_DIR_NOT_FOUND"

R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
R3R1_PREP="$LATEST_R3R1/prep.json"
R3R1_RESULT="$LATEST_R3R1/r46_r13_r3_r1_result.json"

for f in "$R3_POST" "$R3R1_PREP" "$R3R1_RESULT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" "$LATEST_R2" "$R3_POST" "$R3R1_PREP" "$R3R1_RESULT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import importlib
import inspect
import json
import pathlib
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R2=pathlib.Path(sys.argv[2]).resolve()
R3=pathlib.Path(sys.argv[3]).resolve()
R3R1_PREP=pathlib.Path(sys.argv[4]).resolve()
R3R1_RESULT=pathlib.Path(sys.argv[5]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def command_to_dict(command:Any):
    if hasattr(command,"to_dict") and callable(command.to_dict):
        return command.to_dict()
    if hasattr(command,"__dict__"):
        return dict(command.__dict__)
    if isinstance(command,dict):
        return dict(command)
    return {"repr":repr(command)}

r2=obj(R2)
r3=obj(R3)
prep=obj(R3R1_PREP)
r3r1=obj(R3R1_RESULT)

persisted_event_ids=[str(x) for x in (r3.get("event_ids") or [])]
if len(persisted_event_ids)!=1:
    raise RuntimeError(f"persisted event count={len(persisted_event_ids)}")
persisted_event_id=persisted_event_ids[0]

snapshot_path=pathlib.Path(r3["selected_output_snapshot_path"]).resolve()
receipt_path=pathlib.Path(r3["receipt_path"]).resolve()
original_terminal_path=pathlib.Path(r2["original_terminal_path"]).resolve()
duplicate_terminal_path=pathlib.Path(r2["duplicate_terminal_path"]).resolve()

for path in (snapshot_path,receipt_path,original_terminal_path,duplicate_terminal_path):
    if not path.exists():
        raise RuntimeError(f"required artifact missing: {path}")

snapshot=obj(snapshot_path)
receipt=obj(receipt_path)
original_terminal=obj(original_terminal_path)
duplicate_terminal=obj(duplicate_terminal_path)

applied=[str(x) for x in (snapshot.get("applied_terminal_event_ids") or [])]
if persisted_event_id not in applied:
    raise RuntimeError("persisted event absent from persisted snapshot guard")

# Load production command builder.
mod=importlib.import_module("foldbindrl.mcts.interleaved_native_backup_commit")
builder=getattr(mod,"commands_from_terminal_evaluations")
builder_sig=str(inspect.signature(builder))
builder_source=inspect.getsource(builder)

# Call the pure command builder with both exact terminal documents and their
# actual content-addressed artifact SHA. This does not restore or mutate trees.
def call_builder(terminal_doc, terminal_sha):
    sig=inspect.signature(builder)
    kwargs={}
    args=[]
    params=list(sig.parameters.values())
    # Prefer keyword invocation by semantic parameter names.
    for p in params:
        name=p.name
        if name in ("terminal","terminal_evaluations","terminal_artifact"):
            kwargs[name]=terminal_doc
        elif name=="terminal_evaluation_sha256":
            kwargs[name]=terminal_sha
        elif p.default is inspect._empty and p.kind not in (
            inspect.Parameter.VAR_POSITIONAL,
            inspect.Parameter.VAR_KEYWORD,
        ):
            raise RuntimeError(
                "unsupported required command-builder parameter: "
                f"{name}; signature={sig}"
            )
    result=builder(*args,**kwargs)

    # Production currently returns a single NativeTerminalBackupCommand for a
    # single-event terminal artifact. Keep compatibility with possible batch
    # list/tuple or (commands, receipt) forms without assuming one specific ABI.
    receipt=None
    commands=result

    if isinstance(result,tuple):
        # Distinguish an actual tuple of command objects from a
        # (commands, receipt) pair.
        if (
            len(result)==2
            and (
                isinstance(result[0],(list,tuple))
                or hasattr(result[0],"event_id")
                or isinstance(result[0],dict)
            )
            and (
                result[1] is None
                or isinstance(result[1],dict)
                or hasattr(result[1],"to_dict")
            )
        ):
            commands=result[0]
            receipt=result[1]
        else:
            commands=result

    if isinstance(commands,(list,tuple)):
        command_list=list(commands)
    else:
        # Single-command ABI.
        command_list=[commands]

    if not command_list:
        raise RuntimeError("command builder returned zero commands")

    converted=[command_to_dict(x) for x in command_list]
    return converted, receipt

orig_commands,orig_builder_receipt=call_builder(
    original_terminal,
    original_terminal_path.stem,
)
dup_commands,dup_builder_receipt=call_builder(
    duplicate_terminal,
    duplicate_terminal_path.stem,
)

if len(orig_commands)!=1 or len(dup_commands)!=1:
    raise RuntimeError(
        f"expected one command each; original={len(orig_commands)} duplicate={len(dup_commands)}"
    )

orig_cmd=orig_commands[0]
dup_cmd=dup_commands[0]

def first_value(d,*keys):
    for k in keys:
        if k in d and d[k] is not None:
            return d[k]
    return None

def command_event_id(command_dict):
    # Current production NativeTerminalBackupCommand serializes event identity
    # under command["event"]["event_id"]. Keep top-level fallbacks for ABI
    # compatibility with older/newer command surfaces.
    direct=first_value(command_dict,"event_id","terminal_event_id")
    if direct is not None:
        return direct
    event=command_dict.get("event")
    if isinstance(event,dict):
        nested=first_value(event,"event_id","terminal_event_id")
        if nested is not None:
            return nested
    return None

def command_terminal_evaluation_sha(command_dict):
    direct=first_value(
        command_dict,
        "terminal_evaluation_sha256",
        "source_terminal_evaluation_sha256",
    )
    if direct is not None:
        return direct
    event=command_dict.get("event")
    if isinstance(event,dict):
        return first_value(
            event,
            "terminal_evaluation_sha256",
            "source_terminal_evaluation_sha256",
        )
    return None

orig_event_id=command_event_id(orig_cmd)
dup_event_id=command_event_id(dup_cmd)
orig_command_fp=first_value(orig_cmd,"command_fingerprint","fingerprint")
dup_command_fp=first_value(dup_cmd,"command_fingerprint","fingerprint")
orig_command_terminal_sha=command_terminal_evaluation_sha(orig_cmd)
dup_command_terminal_sha=command_terminal_evaluation_sha(dup_cmd)

if orig_event_id is None or dup_event_id is None:
    raise RuntimeError(
        "command builder output does not expose nested or top-level event_id; "
        f"original={orig_cmd} duplicate={dup_cmd}"
    )

orig_event_id=str(orig_event_id)
dup_event_id=str(dup_event_id)
if orig_command_fp is not None:
    orig_command_fp=str(orig_command_fp)
if dup_command_fp is not None:
    dup_command_fp=str(dup_command_fp)

# Receipt persisted identity.
receipt_event_ids=[str(x) for x in (receipt.get("event_ids") or [])]
receipt_command_fps=[str(x) for x in (receipt.get("command_fingerprints") or [])]

# Command-builder identity result.
builder_original_matches_persisted=(orig_event_id==persisted_event_id)
builder_duplicate_matches_persisted=(dup_event_id==persisted_event_id)
event_identity_drift=(orig_event_id!=dup_event_id)
original_command_terminal_sha_matches_artifact=(
    orig_command_terminal_sha==original_terminal_path.stem
)
duplicate_command_terminal_sha_matches_artifact=(
    dup_command_terminal_sha==duplicate_terminal_path.stem
)
command_identity_drift=(
    orig_command_fp is not None
    and dup_command_fp is not None
    and orig_command_fp!=dup_command_fp
)

# Inspect validation/apply guard semantics.
guard_modules=[
    "foldbindrl.mcts.multi_root_native_terminal",
    "foldbindrl.mcts.native_terminal_microbatch",
    "foldbindrl.mcts.packing_puct_tree_snapshot",
]
guard_sources=[]
for name in guard_modules:
    gm=importlib.import_module(name)
    for fname in (
        "_validate_event",
        "_preflight_group",
        "apply_multi_root_native_terminal_microbatch",
        "apply_native_terminal_microbatch",
        "snapshot_tree",
        "restore_tree",
    ):
        fn=getattr(gm,fname,None)
        if fn is None:
            continue
        try:
            src=inspect.getsource(fn)
        except Exception:
            continue
        guard_sources.append({
            "module":name,
            "function":fname,
            "signature":str(inspect.signature(fn)),
            "mentions_event_id":"event_id" in src,
            "mentions_applied_terminal_event_ids":"applied_terminal_event_ids" in src,
            "mentions_duplicate":"duplicate" in src.lower(),
            "source":src,
        })

# Static proof that terminal artifact SHA participates in event identity.
terminal_sha_in_builder=(
    "terminal_evaluation_sha256" in builder_source
    and "event_id" in builder_source
)
command_fp_in_builder=("command_fingerprint" in builder_source)

# Compare only changed top-level terminal provenance.
terminal_diff_keys=sorted(
    key for key in set(original_terminal)|set(duplicate_terminal)
    if original_terminal.get(key)!=duplicate_terminal.get(key)
)

# Remaining-four route from previous stage is independently already ready.
remaining_ready=bool(r3r1.get("remaining_four_no_write_ready"))
remaining_status=(r3r1.get("remaining_probe_result") or {}).get("status")
remaining_count=(r3r1.get("remaining_probe_result") or {}).get("terminal_event_count")

# Classification.
if (
    builder_original_matches_persisted
    and event_identity_drift
    and not builder_duplicate_matches_persisted
    and terminal_sha_in_builder
    and original_command_terminal_sha_matches_artifact
    and duplicate_command_terminal_sha_matches_artifact
):
    classification="REMATERIALIZED_TERMINAL_CREATES_DISTINCT_EVENT_ID_PERSISTED_GUARD_IS_IDENTITY_EXACT"
    duplicate_guard_integrity="NOT_DISPROVEN_BY_PRIOR_PROBE"
elif (
    builder_original_matches_persisted
    and builder_duplicate_matches_persisted
):
    classification="ORIGINAL_AND_DUPLICATE_TERMINALS_MAP_TO_SAME_EVENT_ID"
    duplicate_guard_integrity="REQUIRES_EXACT_RESTORE_REJECTION_TEST"
else:
    classification="EVENT_ID_CONSTRUCTION_DOES_NOT_MATCH_PERSISTED_RECEIPT_EXPECTATION"
    duplicate_guard_integrity="REQUIRES_SOURCE_OR_PROVENANCE_REPAIR_BEFORE_MORE_WRITES"

# Safe route: the prior probe is invalid as a duplicate test if rematerializing
# the terminal creates a new event ID. We can still proceed with the remaining
# four write only after proving persistent guard by a read-only exact-event
# preflight using the original event identity in a supported backed-root
# continuation path. If the production CLI cannot accept old terminal SHA with
# new wave provenance, audit the lower-level pure preflight guard instead.
if classification=="REMATERIALIZED_TERMINAL_CREATES_DISTINCT_EVENT_ID_PERSISTED_GUARD_IS_IDENTITY_EXACT":
    next_route="AUDIT_LOWER_LEVEL_PERSISTED_GUARD_WITH_EXACT_PERSISTED_EVENT_ID_WITHOUT_REMATERIALIZING_TERMINAL"
elif classification=="ORIGINAL_AND_DUPLICATE_TERMINALS_MAP_TO_SAME_EVENT_ID":
    next_route="RUN_NO_WRITE_EXACT_EVENT_RESTORE_REJECTION_PROBE"
else:
    next_route="AUDIT_EVENT_ID_BUILDER_AND_RECEIPT_PROVENANCE_MISMATCH"

report={
    "contract":"r46-r13-r3-r1-r3-persisted-guard-event-construction-audit-v1",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "duplicate_guard_integrity":duplicate_guard_integrity,
    "next_route":next_route,
    "persisted_event_id":persisted_event_id,
    "snapshot_applied_terminal_event_ids":applied,
    "receipt_event_ids":receipt_event_ids,
    "receipt_command_fingerprints":receipt_command_fps,
    "original_terminal_sha256":original_terminal_path.stem,
    "duplicate_terminal_sha256":duplicate_terminal_path.stem,
    "terminal_diff_keys":terminal_diff_keys,
    "builder_signature":builder_sig,
    "builder_source":builder_source,
    "terminal_sha_in_builder":terminal_sha_in_builder,
    "command_fp_in_builder":command_fp_in_builder,
    "original_command":orig_cmd,
    "duplicate_command":dup_cmd,
    "original_event_id":orig_event_id,
    "duplicate_event_id":dup_event_id,
    "original_command_terminal_evaluation_sha256":orig_command_terminal_sha,
    "duplicate_command_terminal_evaluation_sha256":dup_command_terminal_sha,
    "original_command_fingerprint":orig_command_fp,
    "duplicate_command_fingerprint":dup_command_fp,
    "builder_original_matches_persisted":builder_original_matches_persisted,
    "builder_duplicate_matches_persisted":builder_duplicate_matches_persisted,
    "original_command_terminal_sha_matches_artifact":original_command_terminal_sha_matches_artifact,
    "duplicate_command_terminal_sha_matches_artifact":duplicate_command_terminal_sha_matches_artifact,
    "event_identity_drift":event_identity_drift,
    "command_identity_drift":command_identity_drift,
    "guard_sources":guard_sources,
    "remaining_four_no_write_ready":remaining_ready,
    "remaining_four_status":remaining_status,
    "remaining_four_terminal_event_count":remaining_count,
    "production_cache_manifest_unchanged":
        bool(r3r1.get("production_cache_manifest_unchanged")),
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

print("EVENT_ID_CLASSIFICATION="+d["classification"])
print("DUPLICATE_GUARD_INTEGRITY="+d["duplicate_guard_integrity"])
print("NEXT_ROUTE="+d["next_route"])
print("PERSISTED_EVENT_ID="+d["persisted_event_id"])
print("ORIGINAL_TERMINAL_SHA256="+d["original_terminal_sha256"])
print("DUPLICATE_TERMINAL_SHA256="+d["duplicate_terminal_sha256"])
print("TERMINAL_DIFF_KEYS="+",".join(d["terminal_diff_keys"]))
print("BUILDER_SIGNATURE="+d["builder_signature"])
print("TERMINAL_SHA_IN_EVENT_BUILDER="+str(bool(d["terminal_sha_in_builder"])).lower())
print("COMMAND_FP_IN_BUILDER="+str(bool(d["command_fp_in_builder"])).lower())
print("ORIGINAL_EVENT_ID="+d["original_event_id"])
print("DUPLICATE_EVENT_ID="+d["duplicate_event_id"])
print(
    "ORIGINAL_COMMAND_TERMINAL_EVALUATION_SHA256="
    +str(d["original_command_terminal_evaluation_sha256"])
)
print(
    "DUPLICATE_COMMAND_TERMINAL_EVALUATION_SHA256="
    +str(d["duplicate_command_terminal_evaluation_sha256"])
)
print(
    "ORIGINAL_COMMAND_TERMINAL_SHA_MATCHES_ARTIFACT="
    +str(bool(d["original_command_terminal_sha_matches_artifact"])).lower()
)
print(
    "DUPLICATE_COMMAND_TERMINAL_SHA_MATCHES_ARTIFACT="
    +str(bool(d["duplicate_command_terminal_sha_matches_artifact"])).lower()
)
print(
    "BUILDER_ORIGINAL_MATCHES_PERSISTED="
    +str(bool(d["builder_original_matches_persisted"])).lower()
)
print(
    "BUILDER_DUPLICATE_MATCHES_PERSISTED="
    +str(bool(d["builder_duplicate_matches_persisted"])).lower()
)
print("EVENT_IDENTITY_DRIFT="+str(bool(d["event_identity_drift"])).lower())
print("COMMAND_IDENTITY_DRIFT="+str(bool(d["command_identity_drift"])).lower())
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
    "PRODUCTION_CACHE_MANIFEST_UNCHANGED="
    +str(bool(d["production_cache_manifest_unchanged"])).lower()
)

for row in d["guard_sources"]:
    print(
        "GUARD_SOURCE "
        f"module={row['module']} "
        f"function={row['function']} "
        f"signature={row['signature']} "
        f"event_id={str(bool(row['mentions_event_id'])).lower()} "
        f"applied_ids={str(bool(row['mentions_applied_terminal_event_ids'])).lower()} "
        f"duplicate={str(bool(row['mentions_duplicate'])).lower()}"
    )
PY

CLASSIFICATION="$(
  grep '^EVENT_ID_CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
GUARD="$(
  grep '^DUPLICATE_GUARD_INTEGRITY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
REM_READY="$(
  grep '^REMAINING_FOUR_NO_WRITE_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R3_R1_R3_R2_PERSISTED_GUARD_AND_EVENT_CONSTRUCTION_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "R46_R13_R3_R1_R3_SINGLE_COMMAND_RETURN_ABI_FIXED=true"
  echo "R46_R13_R3_R1_R3_NESTED_EVENT_ID_EXTRACTION_FIXED=true"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "EVENT_ID_CLASSIFICATION=$CLASSIFICATION"
  echo "DUPLICATE_GUARD_INTEGRITY=$GUARD"
  echo "REMAINING_FOUR_NO_WRITE_READY=$REM_READY"

  grep -E \
'^(NEXT_ROUTE|PERSISTED_EVENT_ID|ORIGINAL_TERMINAL_SHA256|DUPLICATE_TERMINAL_SHA256|TERMINAL_DIFF_KEYS|BUILDER_SIGNATURE|TERMINAL_SHA_IN_EVENT_BUILDER|COMMAND_FP_IN_BUILDER|ORIGINAL_EVENT_ID|DUPLICATE_EVENT_ID|ORIGINAL_COMMAND_TERMINAL_EVALUATION_SHA256|DUPLICATE_COMMAND_TERMINAL_EVALUATION_SHA256|ORIGINAL_COMMAND_TERMINAL_SHA_MATCHES_ARTIFACT|DUPLICATE_COMMAND_TERMINAL_SHA_MATCHES_ARTIFACT|BUILDER_ORIGINAL_MATCHES_PERSISTED|BUILDER_DUPLICATE_MATCHES_PERSISTED|EVENT_IDENTITY_DRIFT|COMMAND_IDENTITY_DRIFT|REMAINING_FOUR_STATUS|REMAINING_FOUR_TERMINAL_EVENT_COUNT|PRODUCTION_CACHE_MANIFEST_UNCHANGED|GUARD_SOURCE)' \
    "$DETAILS" || true

  if [ "$CLASSIFICATION" = "REMATERIALIZED_TERMINAL_CREATES_DISTINCT_EVENT_ID_PERSISTED_GUARD_IS_IDENTITY_EXACT" ] && [ "$REM_READY" = "true" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R4_PROVE_PERSISTED_GUARD_AT_LOWER_LEVEL_WITH_EXACT_EVENT_ID_THEN_WRITE_REMAINING_FOUR"
  elif [ "$CLASSIFICATION" = "ORIGINAL_AND_DUPLICATE_TERMINALS_MAP_TO_SAME_EVENT_ID" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R4_RUN_EXACT_EVENT_RESTORE_REJECTION_PROBE_NO_WRITE"
  else
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R4_AUDIT_EVENT_ID_RECEIPT_MISMATCH"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R3_R2_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
