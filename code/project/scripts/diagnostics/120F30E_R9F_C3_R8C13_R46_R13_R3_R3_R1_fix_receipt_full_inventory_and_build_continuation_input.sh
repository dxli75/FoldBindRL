#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R3_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_full_five_persisted_state_and_continuation_input_${STAMP}"
REPORT="$OUT/r46_r13_r3_r3_full_persisted_state.json"
ENVFILE="$OUT/continuation.env"
DETAILS="$OUT/r46_r13_r3_r3_details.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_first_persistent_single_event_write_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3R2="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R2_write_remaining_four_events_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R12="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R12_original_provenance_backed_pair_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R11R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R11_R1_resolve_exact_backed_root_pair_*/r46_r13_r2_r11_r1_exact_pair.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_GUARD="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R2_real_restored_tree_exact_duplicate_guard_*/r46_r13_r3_r1_r4_r2_real_tree_guard.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R3R2:-}" ] && [ -d "$LATEST_R3R2" ] \
  || fail 2 "R46_R13_R3_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_R11R1" ] || fail 2 "R46_R13_R2_R11_R1_REPORT_NOT_FOUND"
[ -s "$LATEST_GUARD" ] || fail 2 "R46_R13_R3_R1_R4_R2_GUARD_REPORT_NOT_FOUND"

R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
R3R2_POST="$LATEST_R3R2/r46_r13_r3_r2_post_write_audit.json"
R12_PREP="$LATEST_R12/preflight_inputs.json"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
CONT_MODULE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R3_POST" "$R3R2_POST" "$R12_PREP" "$COMMIT_SCRIPT" "$CONT_MODULE" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

# Hard gates: 1 + 4 persistent events and exact cross-run duplicate guard.
"$PYTHON" - "$R3_POST" "$R3R2_POST" "$LATEST_GUARD" <<'PY'
import json,sys

r3=json.load(open(sys.argv[1]))
r32=json.load(open(sys.argv[2]))
guard=json.load(open(sys.argv[3]))

if not r3.get("persistent_write_verified"):
    raise SystemExit("R46_R13_R3 first persistent write is not verified")
if not r32.get("remaining_four_persistent_write_verified"):
    raise SystemExit("R46_R13_R3_R2 remaining-four write is not verified")
if r32.get("current_wave_terminal_event_persistent_count") != 5:
    raise SystemExit("current wave does not have five persisted terminal events")
if not guard.get("exact_persisted_duplicate_guard_proven"):
    raise SystemExit("exact persisted duplicate guard is not proven")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$R3_POST" \
  "$R3R2_POST" \
  "$R12_PREP" \
  "$LATEST_R11R1" \
  "$LATEST_GUARD" \
  "$COMMIT_SCRIPT" \
  "$CONT_MODULE" \
  "$CONT_RUNNER" \
  "$OUT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import copy
import hashlib
import importlib.util
import inspect
import json
import pathlib
import shlex
import sys
from collections import Counter, defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R3_POST=pathlib.Path(sys.argv[2]).resolve()
R3R2_POST=pathlib.Path(sys.argv[3]).resolve()
R12_PREP=pathlib.Path(sys.argv[4]).resolve()
R11R1=pathlib.Path(sys.argv[5]).resolve()
GUARD=pathlib.Path(sys.argv[6]).resolve()
COMMIT=pathlib.Path(sys.argv[7]).resolve()
CONT_MODULE=pathlib.Path(sys.argv[8]).resolve()
CONT_RUNNER=pathlib.Path(sys.argv[9]).resolve()
OUT=pathlib.Path(sys.argv[10]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def raw_obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def load_dynamic(path:pathlib.Path):
    raw=raw_obj(path)
    contract=raw.get("contract")
    if not isinstance(contract,str) or not contract:
        raise RuntimeError(f"artifact contract absent: {path}")
    return load_content_addressed(path,contract)

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def walk(x:Any,path=()):
    if isinstance(x,dict):
        yield path,x
        for k,v in x.items():
            yield from walk(v,path+(str(k),))
    elif isinstance(x,list):
        for i,v in enumerate(x):
            yield from walk(v,path+(str(i),))

def ids(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

def snapshot_row_sha(row:dict)->str|None:
    for key in (
        "artifact_sha256",
        "tree_snapshot_sha256",
        "snapshot_sha256",
    ):
        value=row.get(key)
        if isinstance(value,str) and value:
            return value
    cache_path=row.get("cache_path")
    if isinstance(cache_path,str) and cache_path:
        return pathlib.Path(cache_path).stem
    return None

def output_rows(receipt:dict)->list[dict]:
    rows=receipt.get("output_tree_snapshots")
    if not isinstance(rows,list):
        raise RuntimeError("receipt output_tree_snapshots absent")
    result=[]
    for row in rows:
        if isinstance(row,dict) and row.get("root_id"):
            result.append(copy.deepcopy(row))
    return result

def unique_rows_by_root(rows:list[dict],label:str)->dict[str,dict]:
    out={}
    for row in rows:
        root=str(row["root_id"])
        if root in out:
            raise RuntimeError(f"{label} duplicate root: {root}")
        out[root]=copy.deepcopy(row)
    return out

r3=raw_obj(R3_POST)
r32=raw_obj(R3R2_POST)
r12=raw_obj(R12_PREP)
r11=raw_obj(R11R1)
guard=raw_obj(GUARD)

if not r3.get("persistent_write_verified"):
    raise RuntimeError("R3 first event not verified")
if not r32.get("remaining_four_persistent_write_verified"):
    raise RuntimeError("R3_R2 remaining four not verified")
if not guard.get("exact_persisted_duplicate_guard_proven"):
    raise RuntimeError("exact persisted duplicate guard not proven")

pair=r11.get("resolved_pair")
if not isinstance(pair,dict):
    raise RuntimeError("R11_R1 resolved backed pair absent")

original_wave_path=pathlib.Path(r12["original_wave"]).resolve()
original_workplan_path=pathlib.Path(r12["original_workplan"]).resolve()
backed_workplan_path=pathlib.Path(pair["workplan_path"]).resolve()
backed_commit_path=pathlib.Path(pair["commit_path"]).resolve()
r3_receipt_path=pathlib.Path(r3["receipt_path"]).resolve()
r32_receipt_path=pathlib.Path(r32["receipt_path"]).resolve()

for path in (
    original_wave_path,original_workplan_path,
    backed_workplan_path,backed_commit_path,
    r3_receipt_path,r32_receipt_path,
):
    if not path.exists():
        raise RuntimeError(f"required persisted artifact missing: {path}")

original_wave_path,original_wave=load_dynamic(original_wave_path)
original_workplan_path,original_workplan=load_dynamic(original_workplan_path)
backed_workplan_path,backed_workplan=load_dynamic(backed_workplan_path)
backed_commit_path,backed_commit=load_dynamic(backed_commit_path)
r3_receipt_path,r3_receipt=load_dynamic(r3_receipt_path)
r32_receipt_path,r32_receipt=load_dynamic(r32_receipt_path)

wave_rows=original_wave.get("tree_snapshot_artifacts")
if not isinstance(wave_rows,list):
    raise RuntimeError("original wave tree_snapshot_artifacts absent")
original_rows=unique_rows_by_root(
    [row for row in wave_rows if isinstance(row,dict) and row.get("root_id")],
    "original wave",
)
if len(original_rows)!=10:
    raise RuntimeError(f"original wave root row count={len(original_rows)}")

wave_roots=set(original_rows)
primary_roots=set(ids(original_workplan,"root_id"))
backed_roots=set(ids(backed_workplan,"root_id"))

partition_checks={
    "wave_root_count_10":len(wave_roots)==10,
    "primary_root_count_8":len(primary_roots)==8,
    "backed_root_count_2":len(backed_roots)==2,
    "primary_backed_disjoint":primary_roots.isdisjoint(backed_roots),
    "primary_union_backed_equals_wave":
        primary_roots|backed_roots==wave_roots,
}
if not all(partition_checks.values()):
    raise RuntimeError(
        "10-root partition differs: "
        +json.dumps(partition_checks,sort_keys=True)
    )

# Persisted output rows from each source:
# - backed commit updates the 2 backed roots;
# - R3 updates the first current-wave primary root;
# - R3_R2 updates the remaining 3 current-wave primary roots.
# Persistent receipts expose the FULL output-tree inventory, not merely the
# roots updated in that commit. Therefore:
#   - backed commit is filtered to the two backed roots;
#   - R3 is filtered to its one proven updated root/path;
#   - R3_R2 is filtered to its three proven updated root/path mappings.
# Do not infer update count from len(receipt["output_tree_snapshots"]).

backed_receipt_rows=unique_rows_by_root(
    output_rows(backed_commit),
    "backed commit full output inventory",
)
r3_receipt_rows=unique_rows_by_root(
    output_rows(r3_receipt),
    "R3 full output inventory",
)
r32_receipt_rows=unique_rows_by_root(
    output_rows(r32_receipt),
    "R3_R2 full output inventory",
)

backed_rows={
    root:copy.deepcopy(backed_receipt_rows[root])
    for root in sorted(backed_roots)
    if root in backed_receipt_rows
}
if set(backed_rows)!=backed_roots:
    raise RuntimeError(
        "backed commit does not expose all backed roots: "
        f"{sorted(backed_rows)} != {sorted(backed_roots)}"
    )

# R3 exact updated root was independently proven by its post-write audit.
r3_updated_root=str(r3["selected_root_id"])
r3_updated_snapshot_path=pathlib.Path(
    r3["selected_output_snapshot_path"]
).resolve()
if not r3_updated_snapshot_path.exists():
    raise RuntimeError(
        f"R3 proven updated snapshot missing: {r3_updated_snapshot_path}"
    )
if r3_updated_root not in r3_receipt_rows:
    raise RuntimeError(
        f"R3 receipt missing proven updated root: {r3_updated_root}"
    )
r3_row=copy.deepcopy(r3_receipt_rows[r3_updated_root])
r3_row_sha=snapshot_row_sha(r3_row)
if r3_row_sha != r3_updated_snapshot_path.stem:
    raise RuntimeError(
        "R3 receipt selected-root snapshot differs from post-write audit: "
        f"receipt={r3_row_sha} audit={r3_updated_snapshot_path.stem}"
    )
r3_rows={r3_updated_root:r3_row}

# R3_R2 post-write audit explicitly records the 3 updated roots and output
# snapshot paths. Use that authority rather than receipt inventory length.
r32_updated_roots=set(str(x) for x in r32["expected_affected_root_ids"])
r32_output_by_root=r32.get("output_tree_by_root")
if not isinstance(r32_output_by_root,dict):
    raise RuntimeError("R3_R2 output_tree_by_root authority absent")
if set(str(x) for x in r32_output_by_root)!=r32_updated_roots:
    raise RuntimeError(
        "R3_R2 output_tree_by_root keys differ from affected roots"
    )

r32_rows={}
for root in sorted(r32_updated_roots):
    if root not in r32_receipt_rows:
        raise RuntimeError(
            f"R3_R2 receipt missing proven updated root: {root}"
        )
    output_path=pathlib.Path(r32_output_by_root[root]).resolve()
    if not output_path.exists():
        raise RuntimeError(
            f"R3_R2 proven updated snapshot missing: {root}:{output_path}"
        )
    row=copy.deepcopy(r32_receipt_rows[root])
    row_sha=snapshot_row_sha(row)
    if row_sha != output_path.stem:
        raise RuntimeError(
            "R3_R2 receipt updated-root snapshot differs from post-write audit: "
            f"root={root} receipt={row_sha} audit={output_path.stem}"
        )
    r32_rows[root]=row

if len(r3_rows)!=1:
    raise RuntimeError(f"R3 proven updated root count={len(r3_rows)}")
if set(r32_rows)!=r32_updated_roots:
    raise RuntimeError("R3_R2 proven updated root set differs")

current_updated_primary=set(r3_rows)|set(r32_rows)
if len(current_updated_primary)!=4:
    raise RuntimeError(
        f"current-wave updated primary root count={len(current_updated_primary)}"
    )
if not current_updated_primary <= primary_roots:
    raise RuntimeError("current-wave updated roots are not all primary roots")

untouched_primary=primary_roots-current_updated_primary
if len(untouched_primary)!=4:
    raise RuntimeError(f"untouched primary root count={len(untouched_primary)}")

# Merge to final persisted 10-root state.
final_rows={}
source_kind={}
for root,row in original_rows.items():
    final_rows[root]=copy.deepcopy(row)
    source_kind[root]="ORIGINAL_UNTOUCHED"

for root,row in backed_rows.items():
    final_rows[root]=copy.deepcopy(row)
    source_kind[root]="HISTORICAL_BACKED_COMMIT"

for root,row in r3_rows.items():
    final_rows[root]=copy.deepcopy(row)
    source_kind[root]="CURRENT_WAVE_EVENT_1_COMMIT"

for root,row in r32_rows.items():
    final_rows[root]=copy.deepcopy(row)
    source_kind[root]="CURRENT_WAVE_EVENTS_2_TO_5_COMMIT"

if set(final_rows)!=wave_roots or len(final_rows)!=10:
    raise RuntimeError("final persisted snapshot map does not cover 10 roots")

source_kind_counts=Counter(source_kind.values())
expected_source_kind_counts={
    "ORIGINAL_UNTOUCHED":4,
    "HISTORICAL_BACKED_COMMIT":2,
    "CURRENT_WAVE_EVENT_1_COMMIT":1,
    "CURRENT_WAVE_EVENTS_2_TO_5_COMMIT":3,
}
if dict(source_kind_counts)!=expected_source_kind_counts:
    raise RuntimeError(
        "final snapshot source-kind counts differ: "
        +json.dumps(dict(source_kind_counts),sort_keys=True)
    )

# Every final snapshot row must resolve to an immutable cache artifact.
final_snapshot_docs={}
final_snapshot_inventory=[]
for root in sorted(final_rows):
    row=final_rows[root]
    artifact_sha=snapshot_row_sha(row)
    if not artifact_sha:
        raise RuntimeError(f"final snapshot SHA absent for root {root}")
    cache_path=row.get("cache_path")
    if isinstance(cache_path,str) and cache_path:
        path=pathlib.Path(cache_path).resolve()
    else:
        path=P/"cache/interleaved_mcts_tree_snapshots"/f"{artifact_sha}.json"
    if not path.exists():
        raise RuntimeError(f"final snapshot file missing: root={root} path={path}")
    if path.stem!=artifact_sha:
        raise RuntimeError(f"final snapshot path/SHA differs for root {root}")
    doc=raw_obj(path)
    if str(doc.get("root_id","")) not in ("",root):
        # Some snapshot documents may not carry root_id top-level; a conflicting
        # top-level root_id is not allowed.
        raise RuntimeError(
            f"final snapshot top-level root differs: {root} vs {doc.get('root_id')}"
        )
    final_snapshot_docs[root]=doc
    final_snapshot_inventory.append({
        "root_id":root,
        "source_kind":source_kind[root],
        "artifact_sha256":artifact_sha,
        "path":str(path),
        "file_sha256":sha(path),
        "search_workplan_sha256":doc.get("search_workplan_sha256"),
        "checkpoint_sha256":doc.get("checkpoint_sha256"),
        "applied_terminal_event_ids":[
            str(x) for x in (doc.get("applied_terminal_event_ids") or [])
        ],
    })

# Current-wave five event IDs = R3 one event + R3_R2 four events.
event1=[str(x) for x in (r3_receipt.get("event_ids") or [])]
event4=[str(x) for x in (r32_receipt.get("event_ids") or [])]
if len(event1)!=1 or len(event4)!=4:
    raise RuntimeError(
        f"persisted event counts differ: first={len(event1)} remaining={len(event4)}"
    )
current_event_ids=event1+event4
if len(set(current_event_ids))!=5:
    raise RuntimeError("current-wave persisted event IDs are not unique")
current_event_set=set(current_event_ids)

# Each current-wave event must appear in exactly one final root snapshot.
event_locations=defaultdict(list)
for root,doc in final_snapshot_docs.items():
    applied={str(x) for x in (doc.get("applied_terminal_event_ids") or [])}
    for event_id in current_event_set & applied:
        event_locations[event_id].append(root)

event_guard_checks={
    "five_unique_current_event_ids":len(current_event_set)==5,
    "each_current_event_present_in_exactly_one_root":
        all(len(event_locations[e])==1 for e in current_event_ids),
}
if not all(event_guard_checks.values()):
    raise RuntimeError(
        "final current-event guard distribution differs: "
        +json.dumps(
            {e:event_locations[e] for e in current_event_ids},
            sort_keys=True,
        )
    )

# Current-wave event distribution must match R3/R3_R2 receipts.
expected_event_root={}
for e in r32["expected_event_ids"]:
    # R3_R2 post audit root_audits encode event IDs by root.
    found=[]
    for root,row in r32["root_audits"].items():
        if e in row.get("event_ids",[]):
            found.append(root)
    if len(found)!=1:
        raise RuntimeError(f"R3_R2 event/root resolution differs for {e}")
    expected_event_root[e]=found[0]
expected_event_root[event1[0]]=r3["selected_root_id"]

event_root_exact=all(
    event_locations[e]==[expected_event_root[e]]
    for e in current_event_ids
)
if not event_root_exact:
    raise RuntimeError("current event/root persisted mapping differs")

# Build full same-tree continuation source wave by replacing all ten snapshot
# rows with the latest persisted snapshot row for each root. Preserve search /
# target / checkpoint / per-root simulation evidence from the original wave.
continuation=copy.deepcopy(original_wave)
continuation["tree_snapshot_artifacts"]=[
    copy.deepcopy(final_rows[str(row["root_id"])])
    for row in wave_rows
    if isinstance(row,dict) and row.get("root_id")
]
if len(continuation["tree_snapshot_artifacts"])!=10:
    raise RuntimeError("continuation snapshot row count differs")

# Original primary workplan/checkpoint provenance is preserved at wave level;
# backed-root lineage remains represented by the backed pair separately.
if continuation.get("search_workplan_sha256") != original_workplan_path.stem:
    raise RuntimeError("continuation wave changed original workplan binding")
if continuation.get("checkpoint_sha256") != original_wave.get("checkpoint_sha256"):
    raise RuntimeError("continuation wave changed checkpoint")

# Use the official content-addressed writer from the persistent entrypoint.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_r3_r3_commit_entrypoint",
    COMMIT,
)
commit_module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(commit_module)
write_helper=getattr(commit_module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("official content-addressed _write helper absent")

continuation_dir=OUT/"same_tree_continuation_source_wave"
continuation_path,continuation_sha=write_helper(
    continuation_dir,
    continuation,
)
if continuation_path is None or continuation_sha is None:
    raise RuntimeError("continuation source wave materialization failed")
continuation_path=pathlib.Path(continuation_path).resolve()
round_path,round_doc=load_dynamic(continuation_path)
if round_path.resolve()!=continuation_path or round_doc!=continuation:
    raise RuntimeError("continuation source wave roundtrip differs")

# Static audit of production continuation module and runner.
module_text=CONT_MODULE.read_text(encoding="utf-8",errors="ignore")
runner_text=CONT_RUNNER.read_text(encoding="utf-8",errors="ignore")
module_tree=ast.parse(module_text)
runner_tree=ast.parse(runner_text)

continuation_functions=[]
for node in module_tree.body:
    if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        continue
    try:
        signature=ast.unparse(node.args)
    except Exception:
        signature=""
    src=ast.get_source_segment(module_text,node) or ast.unparse(node)
    continuation_functions.append({
        "name":node.name,
        "line":node.lineno,
        "signature_ast":signature,
        "mentions_applied_terminal_event_ids":
            "applied_terminal_event_ids" in src,
        "mentions_snapshot":"snapshot" in src.lower(),
        "mentions_checkpoint":"checkpoint" in src.lower(),
        "mentions_workplan":"workplan" in src.lower(),
        "source":src[:24000],
    })

runner_cli=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    if not (
        isinstance(node.func,ast.Attribute)
        and node.func.attr=="add_argument"
    ):
        continue
    args=[]
    for arg in node.args:
        try:
            args.append(ast.literal_eval(arg))
        except Exception:
            pass
    if not args:
        continue
    kwargs={}
    for kw in node.keywords:
        try:
            kwargs[kw.arg]=ast.literal_eval(kw.value)
        except Exception:
            try:
                kwargs[kw.arg]=ast.unparse(kw.value)
            except Exception:
                kwargs[kw.arg]=None
    runner_cli.append({
        "line":node.lineno,
        "args":args,
        "kwargs":kwargs,
    })

runner_calls=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    try:
        src=ast.get_source_segment(runner_text,node) or ast.unparse(node)
    except Exception:
        src=""
    low=src.lower()
    if any(tok in low for tok in (
        "validate_continuation_sources",
        "audit_wave_reuse",
        "restore_tree",
        "continuation",
    )):
        runner_calls.append({
            "line":getattr(node,"lineno",None),
            "source":src[:16000],
        })

continuation_function_names=[row["name"] for row in continuation_functions]
static_continuation_support={
    "validate_continuation_sources_present":
        "validate_continuation_sources" in continuation_function_names,
    "audit_wave_reuse_present":
        "audit_wave_reuse" in continuation_function_names,
    "runner_present":CONT_RUNNER.exists(),
    "runner_has_cli":bool(runner_cli),
    "runner_references_continuation_logic":bool(runner_calls),
}

# Extract the exact current runner CLI so the next stage can wire only supported
# inputs rather than guessing.
cli_option_names=sorted({
    str(arg)
    for row in runner_cli
    for arg in row["args"]
    if isinstance(arg,str) and arg.startswith("--")
})

# Snapshot provenance distribution is intentionally allowed to be partitioned:
# primary-root snapshots bind the primary workplan; backed-root snapshots may
# bind the backed workplan. Check exactly those expected relations.
checkpoint_sha=str(original_wave.get("checkpoint_sha256"))
snapshot_binding_checks={}
for item in final_snapshot_inventory:
    root=item["root_id"]
    workplan_sha=item["search_workplan_sha256"]
    expected_workplan_sha=(
        backed_workplan_path.stem
        if root in backed_roots
        else original_workplan_path.stem
    )
    snapshot_binding_checks[root]={
        "expected_search_workplan_sha256":expected_workplan_sha,
        "observed_search_workplan_sha256":workplan_sha,
        "workplan_binding_exact":workplan_sha==expected_workplan_sha,
        "checkpoint_exact":item["checkpoint_sha256"]==checkpoint_sha,
    }

all_snapshot_bindings_exact=all(
    row["workplan_binding_exact"] and row["checkpoint_exact"]
    for row in snapshot_binding_checks.values()
)

# Current 5-event terminal backup phase is complete only if all production
# receipts/snapshots remain intact and the continuation state is exactly 10-root.
full_state_ready=(
    len(final_snapshot_inventory)==10
    and all_snapshot_bindings_exact
    and all(event_guard_checks.values())
    and event_root_exact
    and r3_receipt.get("exactly_once_backup_status")=="COMPLETE"
    and r32_receipt.get("exactly_once_backup_status")=="COMPLETE"
    and r3_receipt.get("next_wave_status")=="READY"
    and r32_receipt.get("next_wave_status")=="READY"
    and guard.get("exact_persisted_duplicate_guard_proven") is True
)

same_tree_input_ready=(
    full_state_ready
    and all(static_continuation_support.values())
)

# Diagnostic-only authority that explicitly records the merge. This is not a
# production cache/ledger artifact.
authority={
    "contract":"r46-r13-same-tree-continuation-input-authority-v1",
    "target_id":original_wave.get("target_id"),
    "checkpoint_sha256":checkpoint_sha,
    "source_wave_sha256":original_wave_path.stem,
    "source_primary_workplan_sha256":original_workplan_path.stem,
    "source_backed_workplan_sha256":backed_workplan_path.stem,
    "source_backed_commit_sha256":backed_commit_path.stem,
    "current_event_commit_receipts":[
        r3_receipt_path.stem,
        r32_receipt_path.stem,
    ],
    "current_wave_persisted_event_ids":sorted(current_event_set),
    "current_wave_persisted_event_count":5,
    "final_root_snapshot_inventory":final_snapshot_inventory,
    "continuation_source_wave_path":str(continuation_path),
    "continuation_source_wave_sha256":str(continuation_sha),
    "full_state_ready":full_state_ready,
    "same_tree_continuation_input_ready":same_tree_input_ready,
}
authority_path=OUT/"same_tree_continuation_input_authority.json"
authority_path.write_text(
    json.dumps(authority,indent=2,sort_keys=True)+"\n",
    encoding="utf-8",
)

env_path=OUT/"continuation.env"
env_path.write_text(
    "CONTINUATION_SOURCE_WAVE="+shlex.quote(str(continuation_path))+"\n"
    +"CONTINUATION_SOURCE_WAVE_SHA256="+shlex.quote(str(continuation_sha))+"\n"
    +"PRIMARY_WORKPLAN="+shlex.quote(str(original_workplan_path))+"\n"
    +"PRIMARY_WORKPLAN_SHA256="+shlex.quote(original_workplan_path.stem)+"\n"
    +"BACKED_WORKPLAN="+shlex.quote(str(backed_workplan_path))+"\n"
    +"BACKED_WORKPLAN_SHA256="+shlex.quote(backed_workplan_path.stem)+"\n"
    +"BACKED_COMMIT="+shlex.quote(str(backed_commit_path))+"\n"
    +"BACKED_COMMIT_SHA256="+shlex.quote(backed_commit_path.stem)+"\n"
    +"CONTINUATION_INPUT_AUTHORITY="+shlex.quote(str(authority_path))+"\n",
    encoding="utf-8",
)

report={
    "contract":"r46-r13-r3-r3-full-five-persisted-state-and-continuation-input-v1",
    "audit_mode":"READ_ONLY_PLUS_DIAGNOSTIC_CONTENT_ADDRESSED_CONTINUATION_INPUT",
    "original_wave":str(original_wave_path),
    "original_wave_sha256":original_wave_path.stem,
    "primary_workplan":str(original_workplan_path),
    "primary_workplan_sha256":original_workplan_path.stem,
    "backed_workplan":str(backed_workplan_path),
    "backed_workplan_sha256":backed_workplan_path.stem,
    "backed_commit":str(backed_commit_path),
    "backed_commit_sha256":backed_commit_path.stem,
    "r3_commit_receipt":str(r3_receipt_path),
    "r3_commit_receipt_sha256":r3_receipt_path.stem,
    "r3_r2_commit_receipt":str(r32_receipt_path),
    "r3_r2_commit_receipt_sha256":r32_receipt_path.stem,
    "current_wave_persisted_event_ids":sorted(current_event_set),
    "current_wave_persisted_event_count":len(current_event_set),
    "event_locations":{
        event_id:event_locations[event_id]
        for event_id in sorted(current_event_set)
    },
    "event_root_exact":event_root_exact,
    "partition_checks":partition_checks,
    "snapshot_source_kind_counts":dict(sorted(source_kind_counts.items())),
    "receipt_output_inventory_counts":{
        "backed_commit":len(backed_receipt_rows),
        "r3_first_event_commit":len(r3_receipt_rows),
        "r3_r2_remaining_four_commit":len(r32_receipt_rows),
    },
    "proven_updated_root_counts":{
        "backed":len(backed_rows),
        "r3_first_event":len(r3_rows),
        "r3_r2_remaining_four":len(r32_rows),
    },
    "receipt_output_inventory_semantics":"FULL_OUTPUT_TREE_INVENTORY_FILTERED_BY_POST_WRITE_UPDATED_ROOT_AUTHORITIES",
    "final_snapshot_inventory":final_snapshot_inventory,
    "snapshot_binding_checks":snapshot_binding_checks,
    "all_snapshot_bindings_exact":all_snapshot_bindings_exact,
    "event_guard_checks":event_guard_checks,
    "continuation_source_wave":str(continuation_path),
    "continuation_source_wave_sha256":str(continuation_sha),
    "continuation_source_wave_scope":"DIAGNOSTIC_OUTPUT_ONLY",
    "continuation_input_authority":str(authority_path),
    "continuation_module":str(CONT_MODULE),
    "continuation_runner":str(CONT_RUNNER),
    "continuation_functions":continuation_functions,
    "continuation_runner_cli":runner_cli,
    "continuation_runner_cli_options":cli_option_names,
    "continuation_runner_calls":runner_calls,
    "static_continuation_support":static_continuation_support,
    "full_five_event_persisted_state_ready":full_state_ready,
    "same_tree_continuation_input_ready":same_tree_input_ready,
    "source_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
    "env_file":str(env_path),
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print(
    "FULL_FIVE_EVENT_PERSISTED_STATE_READY="
    +str(bool(d["full_five_event_persisted_state_ready"])).lower()
)
print(
    "SAME_TREE_CONTINUATION_INPUT_READY="
    +str(bool(d["same_tree_continuation_input_ready"])).lower()
)
print(
    "CURRENT_WAVE_PERSISTED_EVENT_COUNT="
    +str(d["current_wave_persisted_event_count"])
)
print(
    "CURRENT_WAVE_PERSISTED_EVENT_IDS="
    +",".join(d["current_wave_persisted_event_ids"])
)
print("CONTINUATION_SOURCE_WAVE_SHA256="+d["continuation_source_wave_sha256"])
print("PRIMARY_WORKPLAN_SHA256="+d["primary_workplan_sha256"])
print("BACKED_WORKPLAN_SHA256="+d["backed_workplan_sha256"])
print("BACKED_COMMIT_SHA256="+d["backed_commit_sha256"])
print("R3_COMMIT_RECEIPT_SHA256="+d["r3_commit_receipt_sha256"])
print("R3_R2_COMMIT_RECEIPT_SHA256="+d["r3_r2_commit_receipt_sha256"])
print(
    "SNAPSHOT_SOURCE_KIND_COUNTS="
    +json.dumps(d["snapshot_source_kind_counts"],sort_keys=True,separators=(",",":"))
)
print(
    "RECEIPT_OUTPUT_INVENTORY_COUNTS="
    +json.dumps(d["receipt_output_inventory_counts"],sort_keys=True,separators=(",",":"))
)
print(
    "PROVEN_UPDATED_ROOT_COUNTS="
    +json.dumps(d["proven_updated_root_counts"],sort_keys=True,separators=(",",":"))
)
print(
    "RECEIPT_OUTPUT_INVENTORY_SEMANTICS="
    +d["receipt_output_inventory_semantics"]
)
print(
    "ALL_SNAPSHOT_BINDINGS_EXACT="
    +str(bool(d["all_snapshot_bindings_exact"])).lower()
)
print(
    "EVENT_ROOT_EXACT="
    +str(bool(d["event_root_exact"])).lower()
)
print(
    "CONTINUATION_RUNNER_CLI_OPTIONS="
    +",".join(d["continuation_runner_cli_options"])
)

for key,value in sorted(d["partition_checks"].items()):
    print("PARTITION_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["event_guard_checks"].items()):
    print("EVENT_GUARD_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["static_continuation_support"].items()):
    print("CONTINUATION_SUPPORT %s=%s"%(key,str(bool(value)).lower()))

for item in d["final_snapshot_inventory"]:
    print(
        "FINAL_ROOT "
        f"root_id={item['root_id']} "
        f"source_kind={item['source_kind']} "
        f"snapshot_sha={item['artifact_sha256']} "
        f"workplan_sha={item.get('search_workplan_sha256')} "
        f"checkpoint_sha={item.get('checkpoint_sha256')} "
        f"applied_event_count={len(item.get('applied_terminal_event_ids') or [])}"
    )

for name,row in sorted(d["snapshot_binding_checks"].items()):
    print(
        "SNAPSHOT_BINDING "
        f"root_id={name} "
        f"workplan_exact={str(bool(row['workplan_binding_exact'])).lower()} "
        f"checkpoint_exact={str(bool(row['checkpoint_exact'])).lower()} "
        f"expected_workplan_sha={row['expected_search_workplan_sha256']} "
        f"observed_workplan_sha={row['observed_search_workplan_sha256']}"
    )
PY

FULL_READY="$(
  grep '^FULL_FIVE_EVENT_PERSISTED_STATE_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
CONT_READY="$(
  grep '^SAME_TREE_CONTINUATION_INPUT_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$FULL_READY" = "true" ] && [ "$CONT_READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R3_R3_R1_FULL_FIVE_EVENT_PERSISTED_STATE_AND_SAME_TREE_CONTINUATION_INPUT_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R3_R3_R1_FULL_PERSISTED_STATE_OR_CONTINUATION_INPUT_NOT_FULLY_PROVEN"
  fi

  echo "AUDIT_MODE=READ_ONLY_PLUS_DIAGNOSTIC_CONTENT_ADDRESSED_CONTINUATION_INPUT"
  echo "R46_R13_R3_R3_RECEIPT_FULL_INVENTORY_SEMANTICS_FIXED=true"
  echo "UPDATED_ROOT_AUTHORITY=POST_WRITE_AUDIT_OUTPUT_PATHS_NOT_RECEIPT_INVENTORY_LENGTH"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(FULL_FIVE_EVENT_PERSISTED_STATE_READY|SAME_TREE_CONTINUATION_INPUT_READY|CURRENT_WAVE_PERSISTED_EVENT_COUNT|CURRENT_WAVE_PERSISTED_EVENT_IDS|CONTINUATION_SOURCE_WAVE_SHA256|PRIMARY_WORKPLAN_SHA256|BACKED_WORKPLAN_SHA256|BACKED_COMMIT_SHA256|R3_COMMIT_RECEIPT_SHA256|R3_R2_COMMIT_RECEIPT_SHA256|SNAPSHOT_SOURCE_KIND_COUNTS|RECEIPT_OUTPUT_INVENTORY_COUNTS|PROVEN_UPDATED_ROOT_COUNTS|RECEIPT_OUTPUT_INVENTORY_SEMANTICS|ALL_SNAPSHOT_BINDINGS_EXACT|EVENT_ROOT_EXACT|CONTINUATION_RUNNER_CLI_OPTIONS|PARTITION_CHECK|EVENT_GUARD_CHECK|CONTINUATION_SUPPORT|FINAL_ROOT|SNAPSHOT_BINDING)' \
    "$DETAILS" || true

  if [ "$FULL_READY" = "true" ] && [ "$CONT_READY" = "true" ]; then
    echo "R46_R13_CURRENT_WAVE_TERMINAL_BACKUP_PHASE_COMPLETE=true"
    echo "R46_R13_SAME_TREE_CONTINUATION_INPUT_READY=true"
    echo "NEXT=R46_R14_PREFLIGHT_SAME_TREE_CONTINUATION_USING_PRODUCTION_CONTINUATION_RUNNER_NO_GPU_OR_NO_WRITE_IF_SUPPORTED"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R3_R1_STATUS=PASS"
  else
    echo "R46_R13_CURRENT_WAVE_TERMINAL_BACKUP_PHASE_COMPLETE=unknown"
    echo "R46_R13_SAME_TREE_CONTINUATION_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R3_R1_READ_ONLY_AUDIT_CONTINUATION_INPUT_OR_BINDING_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R3_R1_STATUS=FAIL"
  fi

  echo "CONTINUATION_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$FULL_READY" = "true" ] && [ "$CONT_READY" = "true" ]
