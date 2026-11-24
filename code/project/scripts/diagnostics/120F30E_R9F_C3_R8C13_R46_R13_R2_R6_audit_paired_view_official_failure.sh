#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R6"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_paired_view_official_failure_${STAMP}"
REPORT="$OUT/r46_r13_r2_r6_failure_audit.json"
DETAILS="$OUT/r46_r13_r2_r6_failure_audit.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R5_R1_paired_one_root_wave_terminal_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST:-}" ] && [ -d "$LATEST" ] \
  || fail 2 "R46_R13_R2_R5_R1_RUN_DIR_NOT_FOUND"

PREP="$LATEST/paired_view_prep.json"
RESULT="$LATEST/r46_r13_r2_r5_result.json"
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
    ("SNAPSHOT_ROOT_RUNTIME_ABSENT","snapshot root runtime is absent"),
    ("SNAPSHOT_CONTEXT_RUNTIME_ABSENT","snapshot context runtime is absent"),
    ("BACKED_ROOT_NATIVE_STATE_NOT_PRESERVED","backed-root native terminal state was not preserved"),
    ("NATIVE_BACKUP_RECEIPT_DIFFERS","native backup receipt differs"),
    ("EXACTLY_ONCE_DUPLICATE_GUARD_DIFFERS","exactly-once duplicate guard differs"),
    ("VERIFIED_CONTEXT_IDENTITY_DUPLICATED","verified context identity is duplicated"),
]
failure_class="PAIRED_VIEW_OFFICIAL_FAILURE_REQUIRES_EXACT_REASON"
for klass,needle in known:
    if needle in blob:
        failure_class=klass
        break

wave_path=pathlib.Path(prep["paired_one_root_wave"]).resolve()
terminal_path=pathlib.Path(prep["paired_single_terminal"]).resolve()
search_path=pathlib.Path(prep["search_workplan"]).resolve()

wave=obj(wave_path)
terminal=obj(terminal_path)
search=obj(search_path)

selected_root=str(prep["selected_root_id"])
selected_snapshot=str(prep["selected_snapshot_sha256"])

# Exact root-aware top-level inventories.
root_list_fields={}
for key,value in wave.items():
    if not isinstance(value,list) or not value:
        continue
    if all(isinstance(row,dict) and "root_id" in row for row in value):
        root_list_fields[key]=[
            str(row.get("root_id"))
            for row in value
        ]

foreign_root_fields={
    key:roots
    for key,roots in root_list_fields.items()
    if set(roots)!={selected_root}
}

# Provenance fields visible at top level.
prov_keys=sorted({
    key
    for key in set(wave)|set(terminal)
    if any(tok in key.lower() for tok in ("wave","workplan","search","checkpoint","snapshot","source_"))
})
prov_comparison={}
for key in prov_keys:
    if key in wave or key in terminal:
        prov_comparison[key]={
            "wave":wave.get(key),
            "terminal":terminal.get(key),
        }

# Extract exact official raise + containing IF conditions for all likely errors.
raise_rows=[]
if_rows=[]
for node in ast.walk(tree):
    if isinstance(node,ast.Raise):
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
        if any(needle in src for _,needle in known):
            raise_rows.append({"line":node.lineno,"source":src})
    if isinstance(node,ast.If):
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
        if any(needle in src for _,needle in known):
            if_rows.append({
                "line":node.lineno,
                "test":ast.unparse(node.test),
                "source":src[:12000],
            })

matching_if=[]
if reason:
    for row in if_rows:
        if str(reason) in row["source"]:
            matching_if.append(row)

# Identity coverage after paired-view construction.
def identities(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

summary={
    "wave_root_ids":identities(wave,"root_id"),
    "terminal_root_ids":identities(terminal,"root_id"),
    "search_root_ids":identities(search,"root_id"),
    "wave_task_ids":identities(wave,"task_id"),
    "terminal_task_ids":identities(terminal,"task_id"),
    "search_task_ids":identities(search,"task_id"),
    "wave_context_ids":identities(wave,"context_id"),
    "terminal_context_ids":identities(terminal,"context_id"),
    "search_context_ids":identities(search,"context_id"),
}

result={
    "contract":"r46-r13-r2-r6-paired-view-official-failure-audit-v1",
    "audit_mode":"READ_ONLY",
    "official_result":official,
    "official_reason":reason,
    "failure_class":failure_class,
    "stdout_tail":"\n".join(stdout.splitlines()[-160:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-220:]),
    "trace_lines":trace,
    "paired_one_root_wave":str(wave_path),
    "paired_single_terminal":str(terminal_path),
    "search_workplan":str(search_path),
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "root_list_fields":root_list_fields,
    "foreign_root_fields":foreign_root_fields,
    "provenance_comparison":prov_comparison,
    "identity_summary":summary,
    "matching_raise_surfaces":raise_rows,
    "matching_if_surfaces":matching_if,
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
print(
    "PRODUCTION_CACHE_MANIFEST_UNCHANGED="
    +str(bool(d["production_cache_manifest_unchanged"])).lower()
)
print("FOREIGN_ROOT_FIELD_COUNT="+str(len(d["foreign_root_fields"])))

for key,roots in sorted(d["root_list_fields"].items()):
    print("ROOT_LIST_FIELD key=%s roots=%s"%(key,",".join(roots)))
for key,roots in sorted(d["foreign_root_fields"].items()):
    print("FOREIGN_ROOT_FIELD key=%s roots=%s"%(key,",".join(roots)))

for label,rows in sorted(d["identity_summary"].items()):
    print(label.upper()+"="+",".join(rows))

for key,row in sorted(d["provenance_comparison"].items()):
    print(
        "PROVENANCE "
        f"key={key} "
        f"wave={json.dumps(row['wave'],sort_keys=True,separators=(',',':'))} "
        f"terminal={json.dumps(row['terminal'],sort_keys=True,separators=(',',':'))}"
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
FOREIGN="$(
  grep '^FOREIGN_ROOT_FIELD_COUNT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R6_PAIRED_VIEW_OFFICIAL_NO_WRITE_FAILURE_EXACTLY_AUDITED_READ_ONLY"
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
  echo "FOREIGN_ROOT_FIELD_COUNT=$FOREIGN"

  grep -E \
'^(ROOT_LIST_FIELD|FOREIGN_ROOT_FIELD|WAVE_ROOT_IDS|TERMINAL_ROOT_IDS|SEARCH_ROOT_IDS|WAVE_TASK_IDS|TERMINAL_TASK_IDS|SEARCH_TASK_IDS|WAVE_CONTEXT_IDS|TERMINAL_CONTEXT_IDS|SEARCH_CONTEXT_IDS|PROVENANCE|MATCHING_IF|ENTRY_TRACE|PRODUCTION_CACHE_MANIFEST_UNCHANGED)' \
    "$DETAILS" || true

  echo "NEXT=R46_R13_R2_R7_PATCH_ONLY_THE_CONFIRMED_PAIRED_VIEW_PROVENANCE_OR_INVENTORY_FIELD_AND_RETRY_NO_WRITE_PREFLIGHT"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R6_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
