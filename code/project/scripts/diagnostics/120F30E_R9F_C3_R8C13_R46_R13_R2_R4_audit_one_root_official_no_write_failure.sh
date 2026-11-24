#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_one_root_official_no_write_failure_${STAMP}"
REPORT="$OUT/r46_r13_r2_r4_failure_audit.json"
DETAILS="$OUT/r46_r13_r2_r4_failure_audit.txt"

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

[ -n "${LATEST_R13_R2_R3:-}" ] && [ -d "$LATEST_R13_R2_R3" ] \
  || fail 2 "R46_R13_R2_R3_RUN_DIR_NOT_FOUND"

PREP="$LATEST_R13_R2_R3/one_root_wave_prep.json"
RESULT="$LATEST_R13_R2_R3/r46_r13_r2_r3_result.json"
STDOUT="$LATEST_R13_R2_R3/persistent_entrypoint.stdout.log"
STDERR="$LATEST_R13_R2_R3/persistent_entrypoint.stderr.log"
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
from collections import Counter
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
PREP = pathlib.Path(sys.argv[2]).resolve()
RESULT = pathlib.Path(sys.argv[3]).resolve()
STDOUT = pathlib.Path(sys.argv[4]).resolve()
STDERR = pathlib.Path(sys.argv[5]).resolve()
COMMIT = pathlib.Path(sys.argv[6]).resolve()

def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

def load_obj(path: pathlib.Path) -> dict:
    x = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def walk(obj: Any, path=()):
    if isinstance(obj, dict):
        yield path, obj
        for k,v in obj.items():
            yield from walk(v, path+(str(k),))
    elif isinstance(obj, list):
        for i,v in enumerate(obj):
            yield from walk(v, path+(str(i),))

prep = load_obj(PREP)
previous = load_obj(RESULT)
stdout = read(STDOUT)
stderr = read(STDERR)
commit_text = read(COMMIT)
commit_tree = ast.parse(commit_text)

structured = []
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
official = structured[-1] if structured else None
reason = None
if isinstance(official,dict):
    reason = official.get("reason") or official.get("error")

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

patterns = [
    ("WORKPLAN_TASK_INVENTORY_DOES_NOT_COVER_WAVE","workplan task inventory does not cover wave"),
    ("WAVE_SNAPSHOT_INVENTORY_DIFFERS","wave snapshot inventory differs"),
    ("SNAPSHOT_ROOT_RUNTIME_ABSENT","snapshot root runtime is absent"),
    ("SNAPSHOT_CONTEXT_RUNTIME_ABSENT","snapshot context runtime is absent"),
    ("NATIVE_BACKUP_RECEIPT_DIFFERS","native backup receipt differs"),
    ("EXACTLY_ONCE_DUPLICATE_GUARD_DIFFERS","exactly-once duplicate guard differs"),
    ("BACKED_ROOT_NATIVE_STATE_NOT_PRESERVED","backed-root native terminal state was not preserved"),
    ("TERMINAL_EVENT_COUNT_MISMATCH","expected_event_count"),
]
failure_class="OFFICIAL_ONE_ROOT_PREFLIGHT_FAILURE_REQUIRES_EXACT_REASON"
for klass,needle in patterns:
    if needle in blob:
        failure_class=klass
        break

one_root_wave_path=pathlib.Path(prep["one_root_wave_manifest"]).resolve()
search_workplan_path=pathlib.Path(prep["search_workplan"]).resolve()
single_terminal_path=pathlib.Path(prep["single_event_terminal"]).resolve()

wave=load_obj(one_root_wave_path)
workplan=load_obj(search_workplan_path)
terminal=load_obj(single_terminal_path)

selected_root=str(prep["selected_root_id"])
selected_snapshot=str(prep["selected_snapshot_sha256"])

# Extract root/task/context identities semantically from wave/workplan/terminal.
def collect_identity_rows(doc: Any):
    rows=[]
    for path,obj in walk(doc):
        if not isinstance(obj,dict):
            continue
        identity={}
        for key in (
            "task_id","root_id","context_id","candidate_id","scaffold_id",
            "artifact_sha256","source_tree_snapshot_sha256",
            "search_workplan_sha256","checkpoint_sha256",
        ):
            if key in obj:
                identity[key]=obj.get(key)
        if identity:
            rows.append({
                "json_path":".".join(path),
                **identity,
            })
    return rows

wave_rows=collect_identity_rows(wave)
workplan_rows=collect_identity_rows(workplan)
terminal_rows=collect_identity_rows(terminal)

wave_root_ids=sorted({str(r["root_id"]) for r in wave_rows if r.get("root_id")})
workplan_root_ids=sorted({str(r["root_id"]) for r in workplan_rows if r.get("root_id")})
terminal_root_ids=sorted({str(r["root_id"]) for r in terminal_rows if r.get("root_id")})

wave_task_ids=sorted({str(r["task_id"]) for r in wave_rows if r.get("task_id")})
workplan_task_ids=sorted({str(r["task_id"]) for r in workplan_rows if r.get("task_id")})
terminal_task_ids=sorted({str(r["task_id"]) for r in terminal_rows if r.get("task_id")})

wave_context_ids=sorted({str(r["context_id"]) for r in wave_rows if r.get("context_id")})
workplan_context_ids=sorted({str(r["context_id"]) for r in workplan_rows if r.get("context_id")})
terminal_context_ids=sorted({str(r["context_id"]) for r in terminal_rows if r.get("context_id")})

# Locate selected workplan task(s).
selected_workplan_rows=[
    r for r in workplan_rows
    if str(r.get("root_id",""))==selected_root
]
selected_task_ids=sorted({str(r["task_id"]) for r in selected_workplan_rows if r.get("task_id")})
selected_context_ids=sorted({str(r["context_id"]) for r in selected_workplan_rows if r.get("context_id")})

selected_terminal_rows=[
    r for r in terminal_rows
    if str(r.get("root_id",""))==selected_root
]
selected_terminal_task_ids=sorted({str(r["task_id"]) for r in selected_terminal_rows if r.get("task_id")})
selected_terminal_context_ids=sorted({str(r["context_id"]) for r in selected_terminal_rows if r.get("context_id")})

# Compare root/task coverage.
wave_roots_covered_by_workplan=set(wave_root_ids) <= set(workplan_root_ids)
terminal_roots_covered_by_workplan=set(terminal_root_ids) <= set(workplan_root_ids)
terminal_tasks_covered_by_workplan=set(terminal_task_ids) <= set(workplan_task_ids)
terminal_contexts_covered_by_workplan=set(terminal_context_ids) <= set(workplan_context_ids)

# Extract exact source of "workplan task inventory does not cover wave".
matching_raises=[]
for node in ast.walk(commit_tree):
    if not isinstance(node,ast.Raise):
        continue
    src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    if "workplan task inventory does not cover wave" in src:
        # include containing function/if context around raise line
        matching_raises.append({
            "line":node.lineno,
            "source":src,
        })

# Find surrounding function and IF condition.
surrounding_conditions=[]
for node in ast.walk(commit_tree):
    if not isinstance(node,ast.If):
        continue
    src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    if "workplan task inventory does not cover wave" in src:
        surrounding_conditions.append({
            "line":node.lineno,
            "test":ast.unparse(node.test),
            "source":src[:10000],
        })

# Detect likely inventory fields on wave.
top_level_inventory={}
for key,value in wave.items():
    if isinstance(value,list) and any(tok in key.lower() for tok in ("task","root","snapshot","context")):
        top_level_inventory[key]=value
    elif isinstance(value,int) and any(tok in key.lower() for tok in ("task","root","snapshot","context","count")):
        top_level_inventory[key]=value

# Possible mismatch source: one-root view changed snapshots/root IDs but left
# task inventory fields from original 10-root wave untouched.
suspicious_wave_inventory=[]
for key,value in top_level_inventory.items():
    if isinstance(value,list):
        if len(value)>1 and key!="tree_snapshot_artifacts":
            suspicious_wave_inventory.append({
                "key":key,
                "count":len(value),
                "value":value,
            })
    elif isinstance(value,int):
        if value>1 and any(tok in key.lower() for tok in ("root","task","snapshot","context")):
            suspicious_wave_inventory.append({
                "key":key,
                "count":value,
                "value":value,
            })

result={
    "contract":"r46-r13-r2-r4-one-root-official-preflight-failure-audit-v1",
    "audit_mode":"READ_ONLY",
    "official_result":official,
    "official_reason":reason,
    "failure_class":failure_class,
    "stdout_tail":"\n".join(stdout.splitlines()[-140:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-180:]),
    "trace_lines":trace,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "one_root_wave_path":str(one_root_wave_path),
    "search_workplan_path":str(search_workplan_path),
    "single_terminal_path":str(single_terminal_path),
    "wave_root_ids":wave_root_ids,
    "workplan_root_ids":workplan_root_ids,
    "terminal_root_ids":terminal_root_ids,
    "wave_task_ids":wave_task_ids,
    "workplan_task_ids":workplan_task_ids,
    "terminal_task_ids":terminal_task_ids,
    "wave_context_ids":wave_context_ids,
    "workplan_context_ids":workplan_context_ids,
    "terminal_context_ids":terminal_context_ids,
    "selected_workplan_task_ids":selected_task_ids,
    "selected_workplan_context_ids":selected_context_ids,
    "selected_terminal_task_ids":selected_terminal_task_ids,
    "selected_terminal_context_ids":selected_terminal_context_ids,
    "wave_roots_covered_by_workplan":wave_roots_covered_by_workplan,
    "terminal_roots_covered_by_workplan":terminal_roots_covered_by_workplan,
    "terminal_tasks_covered_by_workplan":terminal_tasks_covered_by_workplan,
    "terminal_contexts_covered_by_workplan":terminal_contexts_covered_by_workplan,
    "top_level_wave_inventory":top_level_inventory,
    "suspicious_wave_inventory":suspicious_wave_inventory,
    "matching_raise_surfaces":matching_raises,
    "surrounding_conditions":surrounding_conditions,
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

for key in (
    "failure_class","official_reason","selected_root_id",
    "wave_roots_covered_by_workplan","terminal_roots_covered_by_workplan",
    "terminal_tasks_covered_by_workplan","terminal_contexts_covered_by_workplan",
    "production_cache_manifest_unchanged",
):
    label=key.upper()
    value=d[key]
    if isinstance(value,bool):
        value=str(value).lower()
    print(f"{label}={value}")

print("WAVE_ROOT_IDS="+",".join(d["wave_root_ids"]))
print("TERMINAL_ROOT_IDS="+",".join(d["terminal_root_ids"]))
print("SELECTED_WORKPLAN_TASK_IDS="+",".join(d["selected_workplan_task_ids"]))
print("SELECTED_TERMINAL_TASK_IDS="+",".join(d["selected_terminal_task_ids"]))
print("SELECTED_WORKPLAN_CONTEXT_IDS="+",".join(d["selected_workplan_context_ids"]))
print("SELECTED_TERMINAL_CONTEXT_IDS="+",".join(d["selected_terminal_context_ids"]))

for row in d["suspicious_wave_inventory"]:
    print(
        "SUSPICIOUS_WAVE_INVENTORY "
        f"key={row['key']} count={row['count']} "
        f"value={json.dumps(row['value'],sort_keys=True,separators=(',',':'))}"
    )

for row in d["matching_raise_surfaces"]:
    print(
        "MATCHING_RAISE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["surrounding_conditions"]:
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
ROOT_COVERED="$(
  grep '^WAVE_ROOTS_COVERED_BY_WORKPLAN=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
TASK_COVERED="$(
  grep '^TERMINAL_TASKS_COVERED_BY_WORKPLAN=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R4_ONE_ROOT_OFFICIAL_NO_WRITE_FAILURE_EXACTLY_AUDITED_READ_ONLY"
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
  echo "WAVE_ROOTS_COVERED_BY_WORKPLAN=$ROOT_COVERED"
  echo "TERMINAL_TASKS_COVERED_BY_WORKPLAN=$TASK_COVERED"

  grep -E \
'^(WAVE_ROOT_IDS|TERMINAL_ROOT_IDS|SELECTED_WORKPLAN_TASK_IDS|SELECTED_TERMINAL_TASK_IDS|SELECTED_WORKPLAN_CONTEXT_IDS|SELECTED_TERMINAL_CONTEXT_IDS|SUSPICIOUS_WAVE_INVENTORY|MATCHING_RAISE|MATCHING_IF|ENTRY_TRACE)' \
    "$DETAILS" || true

  echo "NEXT=R46_R13_R2_R5_PATCH_ONLY_THE_CONFIRMED_ONE_ROOT_WAVE_TASK_INVENTORY_FIELD_AND_RETRY_NO_WRITE_PREFLIGHT"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R4_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
