#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_duplicate_event_identity_${STAMP}"
REPORT="$OUT/r46_r13_r3_r1_r2_duplicate_identity.json"
DETAILS="$OUT/r46_r13_r3_r1_r2_duplicate_identity.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R3R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_cross_run_duplicate_and_remaining_four_route_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_first_persistent_single_event_write_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R12="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R12_original_provenance_backed_pair_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R3R1:-}" ] && [ -d "$LATEST_R3R1" ] \
  || fail 2 "R46_R13_R3_R1_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"

R3R1_PREP="$LATEST_R3R1/prep.json"
R3R1_RESULT="$LATEST_R3R1/r46_r13_r3_r1_result.json"
DUP_STDOUT="$LATEST_R3R1/duplicate_no_write.stdout.log"
DUP_STDERR="$LATEST_R3R1/duplicate_no_write.stderr.log"
R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
R12_PREP="$LATEST_R12/preflight_inputs.json"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$R3R1_PREP" "$R3R1_RESULT" "$DUP_STDOUT" "$DUP_STDERR" \
         "$R3_POST" "$R12_PREP" "$COMMIT_SCRIPT"; do
  [ -e "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" "$R3R1_PREP" "$R3R1_RESULT" "$DUP_STDOUT" "$DUP_STDERR" \
  "$R3_POST" "$R12_PREP" "$COMMIT_SCRIPT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PREP=pathlib.Path(sys.argv[2]).resolve()
RESULT=pathlib.Path(sys.argv[3]).resolve()
DUP_STDOUT=pathlib.Path(sys.argv[4]).resolve()
DUP_STDERR=pathlib.Path(sys.argv[5]).resolve()
R3_POST=pathlib.Path(sys.argv[6]).resolve()
R12_PREP=pathlib.Path(sys.argv[7]).resolve()
COMMIT=pathlib.Path(sys.argv[8]).resolve()

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def text(path:pathlib.Path)->str:
    return path.read_text(encoding="utf-8",errors="ignore")

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

prep=obj(PREP)
result=obj(RESULT)
r3=obj(R3_POST)
r12=obj(R12_PREP)
dup_stdout=text(DUP_STDOUT)
dup_stderr=text(DUP_STDERR)

# Structured duplicate-probe result.
dup=None
for line in reversed([x.strip() for x in dup_stdout.splitlines() if x.strip()]):
    try:
        v=json.loads(line)
    except Exception:
        continue
    if isinstance(v,dict):
        dup=v
        break
dup=dup or {}

persisted_event_ids=[str(x) for x in (r3.get("event_ids") or [])]
if len(persisted_event_ids)!=1:
    raise RuntimeError(f"persisted event count={len(persisted_event_ids)}")
persisted_event_id=persisted_event_ids[0]

duplicate_event_ids=[str(x) for x in (dup.get("event_ids") or [])]
duplicate_command_fps=[str(x) for x in (dup.get("command_fingerprints") or [])]

# Paths and hashes.
original_terminal_path=pathlib.Path(r12["single_event_terminal"]).resolve()
duplicate_terminal_path=pathlib.Path(prep["duplicate_terminal"]).resolve()
continuation_wave_path=pathlib.Path(prep["continuation_wave"]).resolve()
original_wave_path=pathlib.Path(r12["original_wave"]).resolve()
persisted_snapshot_path=pathlib.Path(r3["selected_output_snapshot_path"]).resolve()
persisted_receipt_path=pathlib.Path(r3["receipt_path"]).resolve()

for path in (
    original_terminal_path, duplicate_terminal_path,
    continuation_wave_path, original_wave_path,
    persisted_snapshot_path, persisted_receipt_path,
):
    if not path.exists():
        raise RuntimeError(f"required artifact missing: {path}")

original_terminal=obj(original_terminal_path)
duplicate_terminal=obj(duplicate_terminal_path)
continuation_wave=obj(continuation_wave_path)
original_wave=obj(original_wave_path)
persisted_snapshot=obj(persisted_snapshot_path)
persisted_receipt=obj(persisted_receipt_path)

# Compare the exact terminal views.
all_keys=sorted(set(original_terminal)|set(duplicate_terminal))
terminal_diff={}
for key in all_keys:
    if original_terminal.get(key)!=duplicate_terminal.get(key):
        terminal_diff[key]={
            "original":original_terminal.get(key),
            "duplicate":duplicate_terminal.get(key),
        }

# Persistent event guard state in the R3 output snapshot.
applied=[str(x) for x in (persisted_snapshot.get("applied_terminal_event_ids") or [])]
persisted_event_present=persisted_event_id in applied

# Receipt event / command identity.
receipt_event_ids=[str(x) for x in (persisted_receipt.get("event_ids") or [])]
receipt_command_fps=[str(x) for x in (persisted_receipt.get("command_fingerprints") or [])]

# Search production source tree for definitions that construct event_id,
# command_fingerprint, or consume terminal_evaluation_sha256.
source_hits=[]
for path in [COMMIT] + sorted((P/"src").rglob("*.py")) + sorted((P/"scripts").rglob("*.py")):
    try:
        raw=path.read_text(encoding="utf-8",errors="ignore")
    except Exception:
        continue
    if not any(tok in raw for tok in (
        "terminal_evaluation_sha256",
        "event_id",
        "command_fingerprint",
        "applied_terminal_event_ids",
    )):
        continue
    try:
        tree=ast.parse(raw)
    except Exception:
        continue

    for node in ast.walk(tree):
        if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        try:
            src=ast.get_source_segment(raw,node) or ast.unparse(node)
        except Exception:
            continue
        if not any(tok in src for tok in (
            "terminal_evaluation_sha256",
            "event_id",
            "command_fingerprint",
            "applied_terminal_event_ids",
        )):
            continue
        source_hits.append({
            "path":str(path),
            "function":node.name,
            "line":node.lineno,
            "mentions_terminal_evaluation_sha256":
                "terminal_evaluation_sha256" in src,
            "mentions_event_id":"event_id" in src,
            "mentions_command_fingerprint":"command_fingerprint" in src,
            "mentions_applied_terminal_event_ids":
                "applied_terminal_event_ids" in src,
            "source":src[:24000],
        })

# Focus on functions where event identity and terminal artifact SHA meet.
identity_builder_hits=[
    row for row in source_hits
    if (
        row["mentions_event_id"]
        and row["mentions_terminal_evaluation_sha256"]
    )
]
command_builder_hits=[
    row for row in source_hits
    if (
        row["mentions_command_fingerprint"]
        and row["mentions_terminal_evaluation_sha256"]
    )
]
duplicate_guard_hits=[
    row for row in source_hits
    if row["mentions_applied_terminal_event_ids"]
]

terminal_sha_in_event_identity=bool(identity_builder_hits)
terminal_sha_in_command_identity=bool(command_builder_hits)

# Direct result-based identity relationship.
duplicate_returned_one_event=(len(duplicate_event_ids)==1)
duplicate_event_same_as_persisted=(
    duplicate_returned_one_event
    and duplicate_event_ids[0]==persisted_event_id
)
duplicate_event_differs_from_persisted=(
    duplicate_returned_one_event
    and duplicate_event_ids[0]!=persisted_event_id
)

# Did the duplicate probe actually run as a successful new command?
duplicate_probe_passed=(
    dup.get("status")=="PASS"
    and dup.get("terminal_event_count")==1
)
duplicate_internal_retry_rejected=(dup.get("duplicate_retry_rejected") is True)

# Classify.
if (
    duplicate_probe_passed
    and duplicate_event_differs_from_persisted
    and terminal_sha_in_event_identity
):
    classification="DUPLICATE_PROBE_EVENT_IDENTITY_DRIFT_FROM_REMATERIALIZED_TERMINAL_ARTIFACT"
elif (
    duplicate_probe_passed
    and duplicate_event_same_as_persisted
    and persisted_event_present
):
    classification="PERSISTED_SAME_EVENT_WAS_REAPPLIED_IN_NO_WRITE_RESTORE_REQUIRES_GUARD_AUDIT"
elif (
    not duplicate_probe_passed
    and persisted_event_present
    and (
        "duplicate" in (dup_stdout+"\n"+dup_stderr).lower()
        or "already" in (dup_stdout+"\n"+dup_stderr).lower()
    )
):
    classification="CROSS_RUN_DUPLICATE_REJECTION_PRESENT_OLD_HEURISTIC_MISSED_IT"
elif duplicate_probe_passed and duplicate_event_differs_from_persisted:
    classification="DUPLICATE_PROBE_EVENT_IDENTITY_DRIFT_PROVEN_CAUSE_NOT_YET_STATICALLY_RESOLVED"
else:
    classification="DUPLICATE_PROBE_BEHAVIOR_REQUIRES_FURTHER_READ_ONLY_AUDIT"

# Determine the safe next probe strategy from source semantics.
# If event ID includes terminal_evaluation_sha256, rematerializing the terminal
# necessarily creates a different event. The next audit must preserve the exact
# original terminal artifact SHA and inspect whether the production backed-root
# path can restore the persisted state without changing terminal provenance.
recommended_route=None
if classification=="DUPLICATE_PROBE_EVENT_IDENTITY_DRIFT_FROM_REMATERIALIZED_TERMINAL_ARTIFACT":
    recommended_route=(
        "PRESERVE_EXACT_ORIGINAL_TERMINAL_ARTIFACT_IDENTITY_AND_AUDIT_"
        "BACKED_ROOT_CONTINUATION_INPUT_SEMANTICS_BEFORE_ANY_DUPLICATE_PROBE"
    )
elif classification=="CROSS_RUN_DUPLICATE_REJECTION_PRESENT_OLD_HEURISTIC_MISSED_IT":
    recommended_route="ACCEPT_CROSS_RUN_DUPLICATE_GUARD_AND_PROCEED_TO_REMAINING_FOUR_WRITE"
elif classification=="PERSISTED_SAME_EVENT_WAS_REAPPLIED_IN_NO_WRITE_RESTORE_REQUIRES_GUARD_AUDIT":
    recommended_route="AUDIT_PERSISTED_SNAPSHOT_APPLIED_EVENT_GUARD_BEFORE_ANY_MORE_WRITES"
else:
    recommended_route="AUDIT_EVENT_ID_AND_BACKED_CONTINUATION_SEMANTICS"

report={
    "contract":"r46-r13-r3-r1-r2-duplicate-event-identity-audit-v1",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "recommended_route":recommended_route,
    "persisted_event_id":persisted_event_id,
    "persisted_event_present_in_snapshot":persisted_event_present,
    "receipt_event_ids":receipt_event_ids,
    "receipt_command_fingerprints":receipt_command_fps,
    "duplicate_probe_status":dup.get("status"),
    "duplicate_probe_terminal_event_count":dup.get("terminal_event_count"),
    "duplicate_probe_duplicate_retry_rejected":dup.get("duplicate_retry_rejected"),
    "duplicate_probe_event_ids":duplicate_event_ids,
    "duplicate_probe_command_fingerprints":duplicate_command_fps,
    "duplicate_event_same_as_persisted":duplicate_event_same_as_persisted,
    "duplicate_event_differs_from_persisted":duplicate_event_differs_from_persisted,
    "original_terminal_path":str(original_terminal_path),
    "original_terminal_sha256":original_terminal_path.stem,
    "duplicate_terminal_path":str(duplicate_terminal_path),
    "duplicate_terminal_sha256":duplicate_terminal_path.stem,
    "terminal_artifact_sha_changed":
        original_terminal_path.stem!=duplicate_terminal_path.stem,
    "terminal_top_level_diff":terminal_diff,
    "original_wave_sha256":original_wave_path.stem,
    "continuation_wave_sha256":continuation_wave_path.stem,
    "wave_artifact_sha_changed":
        original_wave_path.stem!=continuation_wave_path.stem,
    "terminal_sha_in_event_identity":terminal_sha_in_event_identity,
    "terminal_sha_in_command_identity":terminal_sha_in_command_identity,
    "identity_builder_hits":identity_builder_hits[:20],
    "command_builder_hits":command_builder_hits[:20],
    "duplicate_guard_hits":duplicate_guard_hits[:20],
    "remaining_four_no_write_ready":
        result.get("remaining_four_no_write_ready"),
    "remaining_four_status":
        (result.get("remaining_probe_result") or {}).get("status"),
    "remaining_four_terminal_event_count":
        (result.get("remaining_probe_result") or {}).get("terminal_event_count"),
    "production_cache_manifest_unchanged":
        result.get("production_cache_manifest_unchanged"),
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

print("DUPLICATE_CLASSIFICATION="+str(d["classification"]))
print("RECOMMENDED_ROUTE="+str(d["recommended_route"]))
print("PERSISTED_EVENT_ID="+str(d["persisted_event_id"]))
print(
    "PERSISTED_EVENT_PRESENT_IN_SNAPSHOT="
    +str(bool(d["persisted_event_present_in_snapshot"])).lower()
)
print("ORIGINAL_TERMINAL_SHA256="+str(d["original_terminal_sha256"]))
print("DUPLICATE_TERMINAL_SHA256="+str(d["duplicate_terminal_sha256"]))
print(
    "TERMINAL_ARTIFACT_SHA_CHANGED="
    +str(bool(d["terminal_artifact_sha_changed"])).lower()
)
print("ORIGINAL_WAVE_SHA256="+str(d["original_wave_sha256"]))
print("CONTINUATION_WAVE_SHA256="+str(d["continuation_wave_sha256"]))
print(
    "WAVE_ARTIFACT_SHA_CHANGED="
    +str(bool(d["wave_artifact_sha_changed"])).lower()
)
print("DUPLICATE_PROBE_STATUS="+str(d["duplicate_probe_status"]))
print(
    "DUPLICATE_PROBE_TERMINAL_EVENT_COUNT="
    +str(d["duplicate_probe_terminal_event_count"])
)
print(
    "DUPLICATE_PROBE_DUPLICATE_RETRY_REJECTED="
    +str(d["duplicate_probe_duplicate_retry_rejected"])
)
print("DUPLICATE_PROBE_EVENT_IDS="+",".join(d["duplicate_probe_event_ids"]))
print(
    "DUPLICATE_EVENT_SAME_AS_PERSISTED="
    +str(bool(d["duplicate_event_same_as_persisted"])).lower()
)
print(
    "DUPLICATE_EVENT_DIFFERS_FROM_PERSISTED="
    +str(bool(d["duplicate_event_differs_from_persisted"])).lower()
)
print(
    "TERMINAL_SHA_IN_EVENT_IDENTITY="
    +str(bool(d["terminal_sha_in_event_identity"])).lower()
)
print(
    "TERMINAL_SHA_IN_COMMAND_IDENTITY="
    +str(bool(d["terminal_sha_in_command_identity"])).lower()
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
    "PRODUCTION_CACHE_MANIFEST_UNCHANGED="
    +str(bool(d["production_cache_manifest_unchanged"])).lower()
)

for key,row in sorted(d["terminal_top_level_diff"].items()):
    print(
        "TERMINAL_DIFF "
        f"key={key} "
        f"original={json.dumps(row['original'],sort_keys=True,separators=(',',':'))} "
        f"duplicate={json.dumps(row['duplicate'],sort_keys=True,separators=(',',':'))}"
    )

for row in d["identity_builder_hits"]:
    print(
        "EVENT_ID_BUILDER "
        f"path={row['path']} function={row['function']} line={row['line']}"
    )
for row in d["command_builder_hits"]:
    print(
        "COMMAND_ID_BUILDER "
        f"path={row['path']} function={row['function']} line={row['line']}"
    )
for row in d["duplicate_guard_hits"]:
    print(
        "DUPLICATE_GUARD_SURFACE "
        f"path={row['path']} function={row['function']} line={row['line']}"
    )
PY

CLASSIFICATION="$(
  grep '^DUPLICATE_CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
ROUTE="$(
  grep '^RECOMMENDED_ROUTE=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
REM_READY="$(
  grep '^REMAINING_FOUR_NO_WRITE_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R3_R1_R2_DUPLICATE_EVENT_IDENTITY_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "DUPLICATE_CLASSIFICATION=$CLASSIFICATION"
  echo "RECOMMENDED_ROUTE=$ROUTE"
  echo "REMAINING_FOUR_NO_WRITE_READY=$REM_READY"

  grep -E \
'^(PERSISTED_EVENT_ID|PERSISTED_EVENT_PRESENT_IN_SNAPSHOT|ORIGINAL_TERMINAL_SHA256|DUPLICATE_TERMINAL_SHA256|TERMINAL_ARTIFACT_SHA_CHANGED|ORIGINAL_WAVE_SHA256|CONTINUATION_WAVE_SHA256|WAVE_ARTIFACT_SHA_CHANGED|DUPLICATE_PROBE_STATUS|DUPLICATE_PROBE_TERMINAL_EVENT_COUNT|DUPLICATE_PROBE_DUPLICATE_RETRY_REJECTED|DUPLICATE_PROBE_EVENT_IDS|DUPLICATE_EVENT_SAME_AS_PERSISTED|DUPLICATE_EVENT_DIFFERS_FROM_PERSISTED|TERMINAL_SHA_IN_EVENT_IDENTITY|TERMINAL_SHA_IN_COMMAND_IDENTITY|REMAINING_FOUR_STATUS|REMAINING_FOUR_TERMINAL_EVENT_COUNT|PRODUCTION_CACHE_MANIFEST_UNCHANGED|TERMINAL_DIFF|EVENT_ID_BUILDER|COMMAND_ID_BUILDER|DUPLICATE_GUARD_SURFACE)' \
    "$DETAILS" || true

  if [ "$CLASSIFICATION" = "CROSS_RUN_DUPLICATE_REJECTION_PRESENT_OLD_HEURISTIC_MISSED_IT" ] && [ "$REM_READY" = "true" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_R3_R2_EXECUTE_REMAINING_FOUR_EVENTS_PERSISTENT_EXACTLY_ONCE_WRITE"
  elif [ "$CLASSIFICATION" = "DUPLICATE_PROBE_EVENT_IDENTITY_DRIFT_FROM_REMATERIALIZED_TERMINAL_ARTIFACT" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R3_AUDIT_EXACT_ORIGINAL_TERMINAL_IDENTITY_WITH_BACKED_ROOT_CONTINUATION_SEMANTICS"
  else
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R3_AUDIT_PERSISTED_EVENT_GUARD_AND_EVENT_ID_CONSTRUCTION"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R2_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
