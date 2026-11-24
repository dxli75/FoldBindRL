#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_official_no_write_preflight_failure_${STAMP}"
REPORT="$OUT/r46_r13_r2_r2_failure_audit.json"
DETAILS="$OUT/r46_r13_r2_r2_failure_audit.txt"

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

[ -n "${LATEST_R13_R2_R1:-}" ] && [ -d "$LATEST_R13_R2_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

PREP="$LATEST_R13_R2_R1/preflight_inputs.json"
RESULT="$LATEST_R13_R2_R1/r46_r13_r2_result.json"
STDOUT="$LATEST_R13_R2_R1/persistent_entrypoint.stdout.log"
STDERR="$LATEST_R13_R2_R1/persistent_entrypoint.stderr.log"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$PREP" "$RESULT" "$STDOUT" "$STDERR" "$COMMIT_SCRIPT"; do
  [ -e "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" \
  "$PREP" \
  "$RESULT" \
  "$STDOUT" \
  "$STDERR" \
  "$COMMIT_SCRIPT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
PREP = pathlib.Path(sys.argv[2]).resolve()
RESULT = pathlib.Path(sys.argv[3]).resolve()
STDOUT = pathlib.Path(sys.argv[4]).resolve()
STDERR = pathlib.Path(sys.argv[5]).resolve()
COMMIT = pathlib.Path(sys.argv[6]).resolve()

def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

prep=json.load(open(PREP))
previous=json.load(open(RESULT))
stdout=read(STDOUT)
stderr=read(STDERR)
commit_text=read(COMMIT)
commit_tree=ast.parse(commit_text)

# Parse the official entrypoint's own structured FAIL/PASS line if present.
structured=[]
for line in stdout.splitlines():
    s=line.strip()
    if not s:
        continue
    try:
        x=json.loads(s)
    except Exception:
        continue
    if isinstance(x,dict):
        structured.append(x)
official=structured[-1] if structured else None

reason = None
if isinstance(official,dict):
    reason = official.get("reason") or official.get("error")

# Exact traceback / exception lines.
trace=[]
for line in stderr.splitlines():
    s=line.strip()
    if (
        s.startswith("Traceback")
        or s.startswith('File "')
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):",s)
    ):
        trace.append(s)

blob=(stdout+"\n"+stderr+"\n"+str(reason or "")).lower()

# Classify the official entrypoint failure.
patterns = [
    ("WAVE_SNAPSHOT_INVENTORY_DIFFERS", "wave snapshot inventory differs"),
    ("WAVE_SNAPSHOT_ROOT_IDENTITY_DUPLICATED", "wave snapshot root identity is duplicated"),
    ("SNAPSHOT_ROOT_RUNTIME_ABSENT", "snapshot root runtime is absent"),
    ("SNAPSHOT_CONTEXT_RUNTIME_ABSENT", "snapshot context runtime is absent"),
    ("BACKED_ROOT_NATIVE_STATE_NOT_PRESERVED", "backed-root native terminal state was not preserved"),
    ("NATIVE_BACKUP_RECEIPT_DIFFERS", "native backup receipt differs"),
    ("EXACTLY_ONCE_DUPLICATE_GUARD_DIFFERS", "exactly-once duplicate guard differs"),
    ("VERIFIED_CONTEXT_IDENTITY_DUPLICATED", "verified context identity is duplicated"),
    ("TERMINAL_CONTRACT_MISMATCH", "terminal"),
    ("WORKPLAN", "workplan"),
    ("CHECKPOINT", "checkpoint"),
    ("PACKING_PROVIDER", "packing provider"),
    ("STATIC_GEOMETRY", "static geometry"),
]
failure_class="OFFICIAL_ENTRYPOINT_FAILURE_REQUIRES_EXACT_REASON"
for klass, needle in patterns:
    if needle in blob:
        failure_class=klass
        break

# Extract all raise statements and lines around the matching reason.
raises=[]
for node in ast.walk(commit_tree):
    if not isinstance(node,ast.Raise):
        continue
    try:
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    except Exception:
        src=""
    raises.append({
        "line":getattr(node,"lineno",None),
        "source":src,
    })

matching_raises=[]
for row in raises:
    src=row["source"].lower()
    if reason and str(reason).lower() in src:
        matching_raises.append(row)
    elif any(token in src for token in (
        "wave snapshot",
        "snapshot root runtime",
        "snapshot context runtime",
        "native backup receipt",
        "exactly-once duplicate guard",
        "backed-root native terminal state",
    )):
        matching_raises.append(row)

# Inspect exact preflight inputs, especially wave and selected single-event terminal.
wave_path=pathlib.Path(prep["wave_manifest"]).resolve()
terminal_path=pathlib.Path(prep["single_event_terminal_path"]).resolve()
search_path=pathlib.Path(prep["search_workplan"]).resolve()

def load_json(path):
    x=json.load(open(path))
    if not isinstance(x,dict):
        raise RuntimeError(f"json object expected: {path}")
    return x

wave=load_json(wave_path)
terminal=load_json(terminal_path)
search=load_json(search_path)

selected_root=str(prep["selected_root_id"])
selected_snapshot=str(prep["source_tree_snapshot_sha256"])
selected_candidate=str(prep["selected_candidate_id"])

# Focused provenance inventory.
wave_snapshot_rows=wave.get("tree_snapshot_artifacts")
if not isinstance(wave_snapshot_rows,list):
    wave_snapshot_rows=[]

wave_snapshot_roots=[]
for row in wave_snapshot_rows:
    if isinstance(row,dict):
        wave_snapshot_roots.append({
            "root_id":row.get("root_id"),
            "artifact_sha256":row.get("artifact_sha256"),
            "cache_path":row.get("cache_path"),
        })

terminal_decisions=terminal.get("decisions")
if not isinstance(terminal_decisions,list):
    terminal_decisions=[]

selected_decision=next(
    (
        row for row in terminal_decisions
        if isinstance(row,dict)
        and str(row.get("candidate_id"))==selected_candidate
    ),
    None,
)

# Does official wave contain exactly the selected root/snapshot?
exact_selected_wave_rows=[
    row for row in wave_snapshot_roots
    if str(row.get("root_id"))==selected_root
    and str(row.get("artifact_sha256"))==selected_snapshot
]
same_root_other_snapshots=[
    row for row in wave_snapshot_roots
    if str(row.get("root_id"))==selected_root
    and str(row.get("artifact_sha256"))!=selected_snapshot
]

result={
    "contract":"r46-r13-r2-r2-official-no-write-preflight-failure-audit-v1",
    "audit_mode":"READ_ONLY",
    "official_structured_result":official,
    "official_reason":reason,
    "failure_class":failure_class,
    "stdout_tail":"\n".join(stdout.splitlines()[-120:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-180:]),
    "trace_lines":trace,
    "matching_raise_surfaces":matching_raises,
    "preflight":{
        "single_event_terminal_path":str(terminal_path),
        "single_event_terminal_sha256":prep["single_event_terminal_sha256"],
        "selected_candidate_id":selected_candidate,
        "selected_root_id":selected_root,
        "selected_snapshot_sha256":selected_snapshot,
        "wave_manifest":str(wave_path),
        "wave_manifest_sha256":prep["wave_manifest_sha256"],
        "search_workplan":str(search_path),
        "search_workplan_sha256":prep["search_workplan_sha256"],
    },
    "wave_snapshot_inventory":wave_snapshot_roots,
    "wave_snapshot_count":len(wave_snapshot_roots),
    "exact_selected_root_snapshot_count":len(exact_selected_wave_rows),
    "same_root_other_snapshot_count":len(same_root_other_snapshots),
    "same_root_other_snapshots":same_root_other_snapshots,
    "selected_decision":selected_decision,
    "single_event_terminal_decision_count":len(terminal_decisions),
    "production_cache_manifest_unchanged":
        bool(previous.get("production_cache_manifest_unchanged")),
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "source_modified":False,
    "cache_modified":False,
    "tree_modified":False,
    "ledger_modified":False,
    "native_backup_executed":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("FAILURE_CLASS="+str(d["failure_class"]))
print("OFFICIAL_REASON="+str(d["official_reason"]))
print("WAVE_SNAPSHOT_COUNT="+str(d["wave_snapshot_count"]))
print(
    "EXACT_SELECTED_ROOT_SNAPSHOT_COUNT="
    +str(d["exact_selected_root_snapshot_count"])
)
print(
    "SAME_ROOT_OTHER_SNAPSHOT_COUNT="
    +str(d["same_root_other_snapshot_count"])
)
print(
    "SINGLE_EVENT_TERMINAL_DECISION_COUNT="
    +str(d["single_event_terminal_decision_count"])
)
print(
    "PRODUCTION_CACHE_MANIFEST_UNCHANGED="
    +str(bool(d["production_cache_manifest_unchanged"])).lower()
)

for row in d["wave_snapshot_inventory"]:
    print(
        "WAVE_SNAPSHOT "
        f"root_id={row.get('root_id')} "
        f"artifact_sha256={row.get('artifact_sha256')} "
        f"cache_path={row.get('cache_path')}"
    )

for row in d["same_root_other_snapshots"]:
    print(
        "SAME_ROOT_OTHER_SNAPSHOT "
        f"root_id={row.get('root_id')} "
        f"artifact_sha256={row.get('artifact_sha256')} "
        f"cache_path={row.get('cache_path')}"
    )

for row in d["matching_raise_surfaces"]:
    print(
        "MATCHING_RAISE "
        f"line={row.get('line')} "
        f"source={str(row.get('source')).replace(chr(10),' ')}"
    )

for row in d["trace_lines"]:
    print("ENTRY_TRACE="+row)

print("ENTRY_STDOUT_TAIL_BEGIN")
print(d["stdout_tail"])
print("ENTRY_STDOUT_TAIL_END")

print("ENTRY_STDERR_TAIL_BEGIN")
print(d["stderr_tail"])
print("ENTRY_STDERR_TAIL_END")
PY

FAILURE="$(
  grep '^FAILURE_CLASS=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
REASON="$(
  grep '^OFFICIAL_REASON=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
EXACT_COUNT="$(
  grep '^EXACT_SELECTED_ROOT_SNAPSHOT_COUNT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
OTHER_COUNT="$(
  grep '^SAME_ROOT_OTHER_SNAPSHOT_COUNT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R2_OFFICIAL_PERSISTENT_ENTRYPOINT_NO_WRITE_FAILURE_EXACTLY_AUDITED_READ_ONLY"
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

  echo "FAILURE_CLASS=$FAILURE"
  echo "OFFICIAL_REASON=$REASON"
  echo "EXACT_SELECTED_ROOT_SNAPSHOT_COUNT=$EXACT_COUNT"
  echo "SAME_ROOT_OTHER_SNAPSHOT_COUNT=$OTHER_COUNT"

  grep -E \
'^(WAVE_SNAPSHOT_COUNT|SINGLE_EVENT_TERMINAL_DECISION_COUNT|PRODUCTION_CACHE_MANIFEST_UNCHANGED|WAVE_SNAPSHOT|SAME_ROOT_OTHER_SNAPSHOT|MATCHING_RAISE|ENTRY_TRACE)' \
    "$DETAILS" || true

  echo "NEXT=R46_R13_R2_R3_PATCH_ONLY_THE_CONFIRMED_OFFICIAL_NO_WRITE_PREFLIGHT_CONTRACT_MISMATCH"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R2_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
