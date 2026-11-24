#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R10_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_snapshot_workplan_checkpoint_binding_${STAMP}"
REPORT="$OUT/r46_r13_r2_r10_binding_audit.json"
DETAILS="$OUT/r46_r13_r2_r10_binding_audit.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R9_paired_workplan_wave_terminal_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST:-}" ] && [ -d "$LATEST" ] \
  || fail 2 "R46_R13_R2_R9_RUN_DIR_NOT_FOUND"

PREP="$LATEST/paired_triple_prep.json"
RESULT="$LATEST/r46_r13_r2_r9_result.json"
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
reason=(official or {}).get("reason") or (official or {}).get("error")

if reason != "tree snapshot workplan/checkpoint binding differs":
    raise RuntimeError(f"unexpected official reason: {reason!r}")

wave_path=pathlib.Path(prep["paired_wave"]).resolve()
terminal_path=pathlib.Path(prep["paired_terminal"]).resolve()
workplan_path=pathlib.Path(prep["paired_workplan"]).resolve()

wave=obj(wave_path)
terminal=obj(terminal_path)
workplan=obj(workplan_path)

selected_root=str(prep["selected_root_id"])
selected_snapshot=str(prep["selected_snapshot_sha256"])
snapshot_path=P/"cache/interleaved_mcts_tree_snapshots"/f"{selected_snapshot}.json"
if not snapshot_path.exists():
    raise RuntimeError(f"selected snapshot missing: {snapshot_path}")
snapshot=obj(snapshot_path)

# Robustly inspect the production source. The official FAIL reason may be
# constructed in a helper/imported function rather than appearing literally
# inside a local Raise node, so absence of an exact Raise is not an audit error.
reason_literal="tree snapshot workplan/checkpoint binding differs"

matching_raises=[]
matching_ifs=[]
binding_if_candidates=[]
binding_raise_candidates=[]
reason_literal_lines=[]

for lineno,line in enumerate(commit_text.splitlines(),start=1):
    if reason_literal in line:
        reason_literal_lines.append({
            "line":lineno,
            "source":line.strip(),
        })

for node in ast.walk(tree):
    try:
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    except Exception:
        src=""
    low=src.lower()

    if isinstance(node,ast.Raise):
        if reason_literal in src:
            matching_raises.append({
                "line":getattr(node,"lineno",None),
                "source":src,
            })
        if "snapshot" in low and ("workplan" in low or "checkpoint" in low):
            binding_raise_candidates.append({
                "line":getattr(node,"lineno",None),
                "source":src[:16000],
            })

    elif isinstance(node,ast.If):
        try:
            test=ast.unparse(node.test)
        except Exception:
            test=""
        if reason_literal in src:
            matching_ifs.append({
                "line":getattr(node,"lineno",None),
                "test":test,
                "source":src[:16000],
            })
        test_low=test.lower()
        if (
            "snapshot" in test_low
            and ("workplan" in test_low or "checkpoint" in test_low)
        ):
            binding_if_candidates.append({
                "line":getattr(node,"lineno",None),
                "test":test,
                "source":src[:16000],
            })

# Also collect string literals mentioning snapshot/workplan/checkpoint binding;
# this catches error text used in helper calls rather than direct Raise nodes.
binding_string_literals=[]
for node in ast.walk(tree):
    if isinstance(node,ast.Constant) and isinstance(node.value,str):
        low=node.value.lower()
        if "snapshot" in low and ("workplan" in low or "checkpoint" in low):
            binding_string_literals.append({
                "line":getattr(node,"lineno",None),
                "value":node.value,
            })

# Collect relevant binding fields recursively so we can see whether the snapshot
# stores them at top-level or inside metadata/provenance.
binding_keys=(
    "search_workplan_sha256",
    "checkpoint_sha256",
    "source_search_run_sha256",
    "source_wave_result_fingerprint",
    "root_id",
    "context_id",
    "task_id",
)
def collect_bindings(doc:Any):
    rows=[]
    for path,row in walk(doc):
        if not isinstance(row,dict):
            continue
        picked={k:row.get(k) for k in binding_keys if k in row}
        # Include any additional key whose name clearly carries workplan or
        # checkpoint provenance, even if this audit did not know it in advance.
        for key,value in row.items():
            low=str(key).lower()
            if ("workplan" in low or "checkpoint" in low) and key not in picked:
                picked[key]=value
        if picked:
            rows.append({
                "json_path":".".join(path),
                **picked,
            })
    return rows

snapshot_bindings=collect_bindings(snapshot)
wave_bindings=collect_bindings(wave)
workplan_bindings=collect_bindings(workplan)
terminal_bindings=collect_bindings(terminal)

# Top-level values are the most likely production comparison surfaces.
top={
    "snapshot_search_workplan_sha256":snapshot.get("search_workplan_sha256"),
    "snapshot_checkpoint_sha256":snapshot.get("checkpoint_sha256"),
    "wave_search_workplan_sha256":wave.get("search_workplan_sha256"),
    "wave_checkpoint_sha256":wave.get("checkpoint_sha256"),
    "workplan_artifact_sha256":workplan_path.stem,
    "workplan_checkpoint_sha256":workplan.get("checkpoint_sha256"),
    "terminal_source_search_run_sha256":terminal.get("source_search_run_sha256"),
    "wave_artifact_sha256":wave_path.stem,
}

# Also inspect common nested snapshot metadata/provenance surfaces.
nested_candidates=[]
for path,row in walk(snapshot):
    if not isinstance(row,dict):
        continue
    if "search_workplan_sha256" in row or "checkpoint_sha256" in row:
        nested_candidates.append({
            "json_path":".".join(path),
            "search_workplan_sha256":row.get("search_workplan_sha256"),
            "checkpoint_sha256":row.get("checkpoint_sha256"),
        })

# Infer exactly which values the source snapshot was originally bound to.
snapshot_workplan_values=sorted({
    str(row["search_workplan_sha256"])
    for row in snapshot_bindings
    if row.get("search_workplan_sha256")
})
snapshot_checkpoint_values=sorted({
    str(row["checkpoint_sha256"])
    for row in snapshot_bindings
    if row.get("checkpoint_sha256")
})

# Current paired artifact values.
paired_workplan_sha=workplan_path.stem
paired_wave_workplan_sha=wave.get("search_workplan_sha256")
paired_wave_checkpoint=wave.get("checkpoint_sha256")

binding_summary={
    "snapshot_workplan_values":snapshot_workplan_values,
    "snapshot_checkpoint_values":snapshot_checkpoint_values,
    "paired_workplan_artifact_sha256":paired_workplan_sha,
    "paired_wave_search_workplan_sha256":paired_wave_workplan_sha,
    "paired_wave_checkpoint_sha256":paired_wave_checkpoint,
    "workplan_checkpoint_sha256":workplan.get("checkpoint_sha256"),
}

# Determine whether the conflict is exactly the immutable snapshot binding vs
# newly derived workplan SHA.
snapshot_bound_to_original_workplan=(
    len(snapshot_workplan_values)==1
    and snapshot_workplan_values[0] != paired_workplan_sha
)
checkpoint_consistent=(
    not snapshot_checkpoint_values
    or paired_wave_checkpoint in snapshot_checkpoint_values
)

# Extract explicit comparison clues from all snapshot/workplan/checkpoint IF
# candidates, not only IFs that contain the exact error literal.
if_tests=[
    row["test"]
    for row in (matching_ifs + binding_if_candidates)
]
explicit_terms={
    "snapshot_vs_workplan_path_stem":any(
        "workplan_path.stem" in t and "snapshot" in t
        for t in if_tests
    ),
    "snapshot_vs_wave_checkpoint":any(
        "checkpoint" in t and "wave" in t and "snapshot" in t
        for t in if_tests
    ),
    "snapshot_vs_workplan_sha_field":any(
        "search_workplan_sha256" in t and "snapshot" in t
        for t in if_tests
    ),
}

trace=[]
for line in stderr.splitlines():
    s=line.strip()
    if (
        s.startswith("Traceback")
        or s.startswith('File "')
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):",s)
    ):
        trace.append(s)

result={
    "contract":"r46-r13-r2-r10-tree-snapshot-workplan-checkpoint-binding-audit-v1",
    "audit_mode":"READ_ONLY",
    "official_reason":reason,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "selected_snapshot_path":str(snapshot_path),
    "paired_workplan":str(workplan_path),
    "paired_workplan_sha256":paired_workplan_sha,
    "paired_wave":str(wave_path),
    "paired_wave_sha256":wave_path.stem,
    "paired_terminal":str(terminal_path),
    "binding_summary":binding_summary,
    "top_level_binding_values":top,
    "snapshot_binding_rows":snapshot_bindings,
    "wave_binding_rows":wave_bindings,
    "workplan_binding_rows":workplan_bindings,
    "terminal_binding_rows":terminal_bindings,
    "snapshot_nested_binding_candidates":nested_candidates,
    "matching_raise_surfaces":matching_raises,
    "matching_if_surfaces":matching_ifs,
    "binding_if_candidates":binding_if_candidates,
    "binding_raise_candidates":binding_raise_candidates,
    "binding_string_literals":binding_string_literals,
    "reason_literal_lines":reason_literal_lines,
    "exact_reason_literal_present_in_local_source":bool(reason_literal_lines),
    "explicit_condition_terms":explicit_terms,
    "snapshot_bound_to_original_workplan":
        snapshot_bound_to_original_workplan,
    "checkpoint_consistent":checkpoint_consistent,
    "production_cache_manifest_unchanged":
        bool(previous.get("production_cache_manifest_unchanged")),
    "stdout_tail":"\n".join(stdout.splitlines()[-120:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-180:]),
    "trace_lines":trace,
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
b=d["binding_summary"]

print("OFFICIAL_REASON="+str(d["official_reason"]))
print("SELECTED_ROOT_ID="+str(d["selected_root_id"]))
print("SELECTED_SNAPSHOT_SHA256="+str(d["selected_snapshot_sha256"]))
print("PAIRED_WORKPLAN_SHA256="+str(d["paired_workplan_sha256"]))
print("PAIRED_WAVE_SHA256="+str(d["paired_wave_sha256"]))
print("SNAPSHOT_WORKPLAN_VALUES="+",".join(b["snapshot_workplan_values"]))
print("SNAPSHOT_CHECKPOINT_VALUES="+",".join(b["snapshot_checkpoint_values"]))
print("PAIRED_WAVE_SEARCH_WORKPLAN_SHA256="+str(b["paired_wave_search_workplan_sha256"]))
print("PAIRED_WAVE_CHECKPOINT_SHA256="+str(b["paired_wave_checkpoint_sha256"]))
print("WORKPLAN_CHECKPOINT_SHA256="+str(b["workplan_checkpoint_sha256"]))
print(
    "SNAPSHOT_BOUND_TO_ORIGINAL_WORKPLAN="
    +str(bool(d["snapshot_bound_to_original_workplan"])).lower()
)
print(
    "CHECKPOINT_CONSISTENT="
    +str(bool(d["checkpoint_consistent"])).lower()
)
print(
    "PRODUCTION_CACHE_MANIFEST_UNCHANGED="
    +str(bool(d["production_cache_manifest_unchanged"])).lower()
)

print(
    "EXACT_REASON_LITERAL_PRESENT_IN_LOCAL_SOURCE="
    +str(bool(d["exact_reason_literal_present_in_local_source"])).lower()
)
print("MATCHING_RAISE_COUNT="+str(len(d["matching_raise_surfaces"])))
print("MATCHING_IF_COUNT="+str(len(d["matching_if_surfaces"])))
print("BINDING_IF_CANDIDATE_COUNT="+str(len(d["binding_if_candidates"])))
print("BINDING_RAISE_CANDIDATE_COUNT="+str(len(d["binding_raise_candidates"])))

for row in d["reason_literal_lines"]:
    print(
        "REASON_LITERAL_LINE "
        f"line={row['line']} "
        f"source={row['source']}"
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

for row in d["binding_if_candidates"]:
    print(
        "BINDING_IF "
        f"line={row['line']} "
        f"test={row['test']}"
    )

for row in d["binding_raise_candidates"]:
    print(
        "BINDING_RAISE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["binding_string_literals"]:
    print(
        "BINDING_STRING "
        f"line={row['line']} "
        f"value={row['value']}"
    )

for row in d["snapshot_nested_binding_candidates"]:
    print(
        "SNAPSHOT_BINDING "
        f"path={row['json_path']} "
        f"search_workplan_sha256={row.get('search_workplan_sha256')} "
        f"checkpoint_sha256={row.get('checkpoint_sha256')}"
    )

for key,value in sorted(d["explicit_condition_terms"].items()):
    print("CONDITION_TERM %s=%s"%(key,str(bool(value)).lower()))

for row in d["trace_lines"]:
    print("ENTRY_TRACE="+row)
PY

ORIGINAL_BINDING="$(
  grep '^SNAPSHOT_BOUND_TO_ORIGINAL_WORKPLAN=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
CHECKPOINT_OK="$(
  grep '^CHECKPOINT_CONSISTENT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R10_R1_TREE_SNAPSHOT_WORKPLAN_CHECKPOINT_BINDING_ROBUSTLY_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "R46_R13_R2_R10_EXACT_RAISE_ASSUMPTION_BUG_FIXED=true"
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
'^(OFFICIAL_REASON|SELECTED_ROOT_ID|SELECTED_SNAPSHOT_SHA256|PAIRED_WORKPLAN_SHA256|PAIRED_WAVE_SHA256|SNAPSHOT_WORKPLAN_VALUES|SNAPSHOT_CHECKPOINT_VALUES|PAIRED_WAVE_SEARCH_WORKPLAN_SHA256|PAIRED_WAVE_CHECKPOINT_SHA256|WORKPLAN_CHECKPOINT_SHA256|SNAPSHOT_BOUND_TO_ORIGINAL_WORKPLAN|CHECKPOINT_CONSISTENT|PRODUCTION_CACHE_MANIFEST_UNCHANGED|EXACT_REASON_LITERAL_PRESENT_IN_LOCAL_SOURCE|MATCHING_RAISE_COUNT|MATCHING_IF_COUNT|BINDING_IF_CANDIDATE_COUNT|BINDING_RAISE_CANDIDATE_COUNT|REASON_LITERAL_LINE|MATCHING_IF|BINDING_IF|BINDING_RAISE|BINDING_STRING|SNAPSHOT_BINDING|CONDITION_TERM|ENTRY_TRACE)' \
    "$DETAILS" || true

  if [ "$ORIGINAL_BINDING" = "true" ] && [ "$CHECKPOINT_OK" = "true" ]; then
    echo "CLASSIFICATION_DETAIL=DERIVED_ONE_ROOT_WORKPLAN_BREAKS_IMMUTABLE_SOURCE_SNAPSHOT_WORKPLAN_BINDING"
    echo "NEXT=R46_R13_R2_R11_AUDIT_SUPPORTED_BACKED_ROOT_OR_ORIGINAL_WORKPLAN_PERSISTENCE_ROUTE_WITHOUT_DERIVING_SOURCE_SNAPSHOT_PROVENANCE"
  else
    echo "CLASSIFICATION_DETAIL=SNAPSHOT_BINDING_FAILURE_REQUIRES_FIELD_SPECIFIC_REPAIR"
    echo "NEXT=R46_R13_R2_R11_AUDIT_EXACT_SNAPSHOT_BINDING_FIELD_REPAIR"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R10_R1_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
