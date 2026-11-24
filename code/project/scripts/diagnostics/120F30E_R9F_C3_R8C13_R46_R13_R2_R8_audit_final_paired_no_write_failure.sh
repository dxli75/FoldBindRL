#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R8"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_final_paired_no_write_failure_${STAMP}"
REPORT="$OUT/r46_r13_r2_r8_failure_audit.json"
DETAILS="$OUT/r46_r13_r2_r8_failure_audit.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R7_paired_one_root_wave_terminal_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST:-}" ] && [ -d "$LATEST" ] \
  || fail 2 "R46_R13_R2_R7_RUN_DIR_NOT_FOUND"

PREP="$LATEST/paired_view_prep.json"
RESULT="$LATEST/r46_r13_r2_f5_result.json"
[ -s "$RESULT" ] || RESULT="$LATEST/r46_r13_r2_r5_result.json"
STDOUT="$LATEST/persistent_entrypoint.stdout.log"
STDERR="$LATEST/persistent_entrypoint.stderr.log"
COMMIT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$PREP" "$RESULT" "$STDOUT" "$STDERR" "$COMMIT"; do
  [ -e "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" "$PREP" "$RESULT" "$STDOUT" "$STDERR" "$COMMIT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PREP=pathlib.Path(sys.argv[2]).resolve()
RESULT=pathlib.Path(sys.argv[3]).resolve()
STDOUT=pathlib.Path(sys.argv[4]).resolve()
STDERR=pathlib.Path(sys.argv[5]).resolve()
COMMIT=pathlib.Path(sys.argv[6]).resolve()

def read(path:pathlib.Path)->str:
    return path.read_text(encoding="utf-8",errors="ignore")

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected object: {path}")
    return x

def walk(x:Any,path=()):
    if isinstance(x,dict):
        yield path,x
        for k,v in x.items():
            yield from walk(v,path+(str(k),))
    elif isinstance(x,list):
        for i,v in enumerate(x):
            yield from walk(v,path+(str(i),))

prep=obj(PREP)
previous=obj(RESULT)
stdout=read(STDOUT)
stderr=read(STDERR)
commit_text=read(COMMIT)
tree=ast.parse(commit_text)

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
reason=None
if isinstance(official,dict):
    reason=official.get("reason") or official.get("error")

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

known=[
    ("WORKPLAN_TASK_INVENTORY_DOES_NOT_COVER_WAVE","workplan task inventory does not cover wave"),
    ("WAVE_TERMINAL_PROVENANCE_DIFFERS","wave/terminal provenance differs"),
    ("WAVE_SNAPSHOT_INVENTORY_DIFFERS","wave snapshot inventory differs"),
    ("WAVE_SNAPSHOT_ROOT_IDENTITY_DUPLICATED","wave snapshot root identity is duplicated"),
    ("VERIFIED_CONTEXT_IDENTITY_DUPLICATED","verified context identity is duplicated"),
    ("SNAPSHOT_ROOT_RUNTIME_ABSENT","snapshot root runtime is absent"),
    ("SNAPSHOT_CONTEXT_RUNTIME_ABSENT","snapshot context runtime is absent"),
    ("BACKED_ROOT_NATIVE_STATE_NOT_PRESERVED","backed-root native terminal state was not preserved"),
    ("NATIVE_BACKUP_RECEIPT_DIFFERS","native backup receipt differs"),
    ("EXACTLY_ONCE_DUPLICATE_GUARD_DIFFERS","exactly-once duplicate guard differs"),
    ("TREE_SNAPSHOT_PACKING_PROVIDER_IDENTITY_DIFFERS","tree snapshot packing provider identity differs"),
    ("ON_DEMAND_RESTORATION_REQUIRES_PHYSICAL_PROVIDER","on-demand tree restoration requires physical provider"),
    ("RESTORED_TREE_FINGERPRINT_DIFFERS","restored tree does not reproduce snapshot fingerprint"),
]
failure_class="FINAL_PAIRED_VIEW_OFFICIAL_FAILURE_REQUIRES_EXACT_REASON"
for klass,needle in known:
    if needle in blob:
        failure_class=klass
        break

wave_path=pathlib.Path(prep["paired_one_root_wave"]).resolve()
terminal_path=pathlib.Path(prep["paired_single_terminal"]).resolve()
search_path=pathlib.Path(prep["search_workplan"]).resolve()

wave=obj(wave_path)
terminal=obj(terminal_path)
workplan=obj(search_path)

selected_root=str(prep["selected_root_id"])
selected_snapshot=str(prep["selected_snapshot_sha256"])

# Re-evaluate the exact four provenance equalities independently.
provenance_checks={
    "wave_target_equals_terminal_target":
        wave.get("target_id")==terminal.get("target_id"),
    "wave_target_equals_workplan_target":
        wave.get("target_id")==workplan.get("target_id"),
    "wave_search_workplan_sha_equals_workplan_artifact":
        wave.get("search_workplan_sha256")==search_path.stem,
    "terminal_source_search_run_sha_equals_wave_artifact":
        terminal.get("source_search_run_sha256")==wave_path.stem,
}

# Root-aware inventory sanity after the paired construction.
root_inventory={}
foreign_root_fields={}
for key,value in wave.items():
    if not isinstance(value,list) or not value:
        continue
    if all(isinstance(row,dict) and "root_id" in row for row in value):
        roots=sorted({str(row.get("root_id")) for row in value})
        root_inventory[key]=roots
        if roots != [selected_root]:
            foreign_root_fields[key]=roots

# Extract exact official raise and containing IF for current reason.
all_raises=[]
all_ifs=[]
for node in ast.walk(tree):
    if isinstance(node,ast.Raise):
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
        all_raises.append({
            "line":node.lineno,
            "source":src,
        })
    elif isinstance(node,ast.If):
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
        all_ifs.append({
            "line":node.lineno,
            "test":ast.unparse(node.test),
            "source":src[:14000],
        })

matching_raises=[]
matching_ifs=[]
if reason:
    r=str(reason)
    matching_raises=[row for row in all_raises if r in row["source"]]
    matching_ifs=[row for row in all_ifs if r in row["source"]]

# If no exact reason string is present in source (e.g. downstream exception
# propagated into generic FAIL), collect IF/raise surfaces around likely runtime
# phases after provenance.
if not matching_raises and not matching_ifs:
    phase_tokens=(
        "snapshot root runtime is absent",
        "snapshot context runtime is absent",
        "native backup receipt differs",
        "exactly-once duplicate guard differs",
        "backed-root native terminal state was not preserved",
        "wave snapshot inventory differs",
    )
    matching_raises=[
        row for row in all_raises
        if any(tok in row["source"] for tok in phase_tokens)
    ]
    matching_ifs=[
        row for row in all_ifs
        if any(tok in row["source"] for tok in phase_tokens)
    ]

# Current exact identity sets.
def ids(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

identity={
    "wave_root_ids":ids(wave,"root_id"),
    "terminal_root_ids":ids(terminal,"root_id"),
    "workplan_root_ids":ids(workplan,"root_id"),
    "wave_task_ids":ids(wave,"task_id"),
    "terminal_task_ids":ids(terminal,"task_id"),
    "workplan_task_ids":ids(workplan,"task_id"),
    "wave_context_ids":ids(wave,"context_id"),
    "terminal_context_ids":ids(terminal,"context_id"),
    "workplan_context_ids":ids(workplan,"context_id"),
}

# Determine rough phase reached from official reason.
if failure_class in (
    "SNAPSHOT_ROOT_RUNTIME_ABSENT",
    "SNAPSHOT_CONTEXT_RUNTIME_ABSENT",
    "TREE_SNAPSHOT_PACKING_PROVIDER_IDENTITY_DIFFERS",
    "ON_DEMAND_RESTORATION_REQUIRES_PHYSICAL_PROVIDER",
    "RESTORED_TREE_FINGERPRINT_DIFFERS",
):
    phase="TREE_RESTORE_PHASE"
elif failure_class in (
    "NATIVE_BACKUP_RECEIPT_DIFFERS",
    "EXACTLY_ONCE_DUPLICATE_GUARD_DIFFERS",
    "BACKED_ROOT_NATIVE_STATE_NOT_PRESERVED",
):
    phase="NATIVE_BACKUP_OR_DUPLICATE_GUARD_PHASE"
elif failure_class in (
    "WAVE_TERMINAL_PROVENANCE_DIFFERS",
    "WORKPLAN_TASK_INVENTORY_DOES_NOT_COVER_WAVE",
    "WAVE_SNAPSHOT_INVENTORY_DIFFERS",
    "WAVE_SNAPSHOT_ROOT_IDENTITY_DUPLICATED",
):
    phase="PRE_BACKUP_CONTRACT_PHASE"
else:
    phase="UNKNOWN_FROM_REASON"

result={
    "contract":"r46-r13-r2-r8-final-paired-view-official-failure-audit-v1",
    "audit_mode":"READ_ONLY",
    "official_result":official,
    "official_reason":reason,
    "failure_class":failure_class,
    "failure_phase":phase,
    "entrypoint_stdout_tail":"\n".join(stdout.splitlines()[-180:]),
    "entrypoint_stderr_tail":"\n".join(stderr.splitlines()[-240:]),
    "trace_lines":trace,
    "paired_one_root_wave":str(wave_path),
    "paired_one_root_wave_sha256":wave_path.stem,
    "paired_single_terminal":str(terminal_path),
    "paired_single_terminal_sha256":terminal_path.stem,
    "search_workplan":str(search_path),
    "search_workplan_sha256":search_path.stem,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "provenance_checks":provenance_checks,
    "all_provenance_checks_pass":all(provenance_checks.values()),
    "root_inventory":root_inventory,
    "foreign_root_fields":foreign_root_fields,
    "identity_summary":identity,
    "matching_raise_surfaces":matching_raises,
    "matching_if_surfaces":matching_ifs,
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
print("FAILURE_PHASE="+str(d["failure_phase"]))
print("OFFICIAL_REASON="+str(d["official_reason"]))
print(
    "ALL_PROVENANCE_CHECKS_PASS="
    +str(bool(d["all_provenance_checks_pass"])).lower()
)
print(
    "FOREIGN_ROOT_FIELD_COUNT="
    +str(len(d["foreign_root_fields"]))
)
print(
    "PRODUCTION_CACHE_MANIFEST_UNCHANGED="
    +str(bool(d["production_cache_manifest_unchanged"])).lower()
)

for key,value in sorted(d["provenance_checks"].items()):
    print("PROVENANCE_CHECK %s=%s"%(key,str(bool(value)).lower()))

for key,roots in sorted(d["root_inventory"].items()):
    print("ROOT_INVENTORY key=%s roots=%s"%(key,",".join(roots)))

for label,values in sorted(d["identity_summary"].items()):
    print(label.upper()+"="+",".join(values))

for row in d["matching_raise_surfaces"]:
    print(
        "MATCHING_RAISE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
for row in d["matching_if_surfaces"]:
    print(
        "MATCHING_IF "
        f"line={row['line']} "
        f"test={row['test']}"
    )
    print(
        "MATCHING_IF_SOURCE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
for row in d["trace_lines"]:
    print("ENTRY_TRACE="+row)

print("ENTRY_STDOUT_TAIL_BEGIN")
print(d["entrypoint_stdout_tail"])
print("ENTRY_STDOUT_TAIL_END")
print("ENTRY_STDERR_TAIL_BEGIN")
print(d["entrypoint_stderr_tail"])
print("ENTRY_STDERR_TAIL_END")
PY

FAILURE="$(
  grep '^FAILURE_CLASS=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
PHASE="$(
  grep '^FAILURE_PHASE=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
REASON="$(
  grep '^OFFICIAL_REASON=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
PROV="$(
  grep '^ALL_PROVENANCE_CHECKS_PASS=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
FOREIGN="$(
  grep '^FOREIGN_ROOT_FIELD_COUNT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R8_FINAL_PAIRED_VIEW_OFFICIAL_NO_WRITE_FAILURE_EXACTLY_AUDITED_READ_ONLY"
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
  echo "FAILURE_PHASE=$PHASE"
  echo "OFFICIAL_REASON=$REASON"
  echo "ALL_PROVENANCE_CHECKS_PASS=$PROV"
  echo "FOREIGN_ROOT_FIELD_COUNT=$FOREIGN"

  grep -E \
'^(PROVENANCE_CHECK|ROOT_INVENTORY|WAVE_ROOT_IDS|TERMINAL_ROOT_IDS|WORKPLAN_ROOT_IDS|WAVE_TASK_IDS|TERMINAL_TASK_IDS|WORKPLAN_TASK_IDS|WAVE_CONTEXT_IDS|TERMINAL_CONTEXT_IDS|WORKPLAN_CONTEXT_IDS|MATCHING_RAISE|MATCHING_IF|ENTRY_TRACE|PRODUCTION_CACHE_MANIFEST_UNCHANGED)' \
    "$DETAILS" || true

  echo "NEXT=R46_R13_R2_R9_PATCH_ONLY_THE_CONFIRMED_FINAL_OFFICIAL_NO_WRITE_FAILURE"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R8_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
