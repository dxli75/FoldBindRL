#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R11"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_backed_root_original_provenance_route_${STAMP}"
REPORT="$OUT/r46_r13_r2_r11_backed_root_route.json"
DETAILS="$OUT/r46_r13_r2_r11_backed_root_route.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R10="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R10_R1_audit_snapshot_workplan_checkpoint_binding_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R10" ] || fail 2 "R46_R13_R2_R10_R1_SUMMARY_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R10_R1_STATUS=PASS$' "$LATEST_R10" \
  || fail 2 "R46_R13_R2_R10_R1_NOT_PASS"
grep -q '^SNAPSHOT_BOUND_TO_ORIGINAL_WORKPLAN=true$' "$LATEST_R10" \
  || fail 2 "SOURCE_SNAPSHOT_NOT_PROVEN_BOUND_TO_ORIGINAL_WORKPLAN"
grep -q '^CHECKPOINT_CONSISTENT=true$' "$LATEST_R10" \
  || fail 2 "CHECKPOINT_NOT_PROVEN_CONSISTENT"

BASE_PREP="$LATEST_R1/preflight_inputs.json"
[ -s "$BASE_PREP" ] || fail 2 "R46_R13_R2_R1_PREP_NOT_FOUND"

COMMIT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
[ -s "$COMMIT" ] || fail 2 "PERSISTENT_ENTRYPOINT_NOT_FOUND"

"$PYTHON" - \
  "$PROJECT" "$BASE_PREP" "$COMMIT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import importlib.util
import json
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
BASE_PREP=pathlib.Path(sys.argv[2]).resolve()
COMMIT=pathlib.Path(sys.argv[3]).resolve()

def load_obj(path:pathlib.Path)->dict:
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

def ids(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

base=load_obj(BASE_PREP)

original_wave_path=pathlib.Path(base["wave_manifest"]).resolve()
original_workplan_path=pathlib.Path(base["search_workplan"]).resolve()
selected_root=str(base["selected_root_id"])
selected_snapshot=str(base["source_tree_snapshot_sha256"])

original_wave=load_obj(original_wave_path)
original_workplan=load_obj(original_workplan_path)

wave_roots=set(ids(original_wave,"root_id"))
primary_roots=set(ids(original_workplan,"root_id"))
missing_roots=sorted(wave_roots-primary_roots)
extra_primary_roots=sorted(primary_roots-wave_roots)

# Import runtime module for actual CLI/constants.
sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_backed_route_entrypoint",
    COMMIT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)

runtime_contract_constants={
    name:value
    for name,value in vars(module).items()
    if isinstance(value,str)
    and "CONTRACT" in name.upper()
    and any(tok in name.upper() for tok in ("BACKED","WORKPLAN","COMMIT","WAVE"))
}

commit_text=COMMIT.read_text(encoding="utf-8",errors="ignore")
tree=ast.parse(commit_text)

# Exact CLI presence and parser destinations.
cli_args=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Call):
        continue
    func=node.func
    if not (
        isinstance(func,ast.Attribute)
        and func.attr=="add_argument"
    ):
        continue
    positional=[]
    for arg in node.args:
        try:
            positional.append(ast.literal_eval(arg))
        except Exception:
            pass
    if not positional:
        continue
    if any(str(x) in ("--backed-root-workplan","--backed-root-commit") for x in positional):
        kwargs={}
        for kw in node.keywords:
            try:
                kwargs[kw.arg]=ast.literal_eval(kw.value)
            except Exception:
                try:
                    kwargs[kw.arg]=ast.unparse(kw.value)
                except Exception:
                    kwargs[kw.arg]=None
        cli_args.append({
            "line":node.lineno,
            "args":positional,
            "kwargs":kwargs,
        })

# Extract the complete function that contains the primary/backed inventory
# error. This gives the exact supported set partition semantics.
inventory_functions=[]
for node in ast.walk(tree):
    if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        continue
    src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    if "workplan task inventory does not cover wave" in src:
        inventory_functions.append({
            "name":node.name,
            "line":node.lineno,
            "source":src,
        })

# Extract all local source snippets using backed_workplan/backed_commit.
backed_surfaces=[]
for node in ast.walk(tree):
    if not isinstance(node,(ast.FunctionDef,ast.If,ast.Assign,ast.AnnAssign,ast.Call)):
        continue
    try:
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    except Exception:
        continue
    low=src.lower()
    if "backed_workplan" in low or "backed_commit" in low or "backed-root" in low:
        backed_surfaces.append({
            "type":type(node).__name__,
            "line":getattr(node,"lineno",None),
            "source":src[:20000],
        })

# Extract calls that load backed-root artifacts and any contract symbols used.
backed_contract_symbol_names=sorted({
    node.id
    for node in ast.walk(tree)
    if isinstance(node,ast.Name)
    and ("BACKED" in node.id.upper())
    and ("CONTRACT" in node.id.upper())
})

# Search likely persistent-artifact locations for JSON documents that either
# advertise backed-root semantics or contain ALL currently missing roots.
# Read-only and bounded: skip files > 8 MiB.
search_roots=[
    P/"cache",
    P/"runs",
    P/"outputs",
]
candidate_artifacts=[]
seen=set()
missing_set=set(missing_roots)

for root in search_roots:
    if not root.exists():
        continue
    for path in root.rglob("*.json"):
        try:
            st=path.stat()
        except OSError:
            continue
        if st.st_size>8*1024*1024:
            continue
        sp=str(path)
        if sp in seen:
            continue
        seen.add(sp)
        try:
            raw=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue

        low=raw.lower()
        filename_low=path.name.lower()
        maybe_backed=(
            "backed-root" in low
            or "backed_root" in low
            or "backed-root" in filename_low
            or "backed_root" in filename_low
        )
        contains_missing=(
            bool(missing_set)
            and all(r in raw for r in missing_set)
        )
        if not maybe_backed and not contains_missing:
            continue

        try:
            doc=json.loads(raw)
        except Exception:
            continue
        if not isinstance(doc,dict):
            continue

        doc_roots=set(ids(doc,"root_id"))
        contract=doc.get("contract")
        candidate_artifacts.append({
            "path":sp,
            "sha256":path.stem if re.fullmatch(r"[0-9a-f]{64}",path.stem) else None,
            "contract":contract,
            "root_ids":sorted(doc_roots),
            "covers_all_missing_roots":missing_set <= doc_roots if missing_set else False,
            "exact_missing_root_set":doc_roots==missing_set if missing_set else False,
            "has_backed_root_marker":maybe_backed,
            "checkpoint_sha256":doc.get("checkpoint_sha256"),
            "search_workplan_sha256":doc.get("search_workplan_sha256"),
            "backed_root_workplan_sha256":doc.get("backed_root_workplan_sha256"),
            "backed_root_commit_sha256":doc.get("backed_root_commit_sha256"),
            "exactly_once_backup_status":doc.get("exactly_once_backup_status"),
            "next_wave_status":doc.get("next_wave_status"),
        })

# Prefer explicit backed markers and exact coverage, then recent-ish path order.
candidate_artifacts.sort(
    key=lambda r:(
        not r["has_backed_root_marker"],
        not r["exact_missing_root_set"],
        not r["covers_all_missing_roots"],
        r["path"],
    )
)
candidate_artifacts=candidate_artifacts[:80]

# Pair candidate workplan/commit artifacts by explicit SHA references when
# available or exact missing-root coverage.
workplan_candidates=[
    r for r in candidate_artifacts
    if (
        "workplan" in str(r.get("contract","")).lower()
        or "workplan" in pathlib.Path(r["path"]).name.lower()
    )
]
commit_candidates=[
    r for r in candidate_artifacts
    if (
        "commit" in str(r.get("contract","")).lower()
        or "commit" in pathlib.Path(r["path"]).name.lower()
        or r.get("exactly_once_backup_status") is not None
    )
]

candidate_pairs=[]
for w in workplan_candidates:
    for c in commit_candidates:
        wsha=w.get("sha256")
        csha=c.get("sha256")
        explicit=(
            (c.get("backed_root_workplan_sha256") and c.get("backed_root_workplan_sha256")==wsha)
            or (w.get("backed_root_commit_sha256") and w.get("backed_root_commit_sha256")==csha)
        )
        exact=(
            w.get("exact_missing_root_set")
            and c.get("covers_all_missing_roots")
        )
        if explicit or exact:
            candidate_pairs.append({
                "workplan_path":w["path"],
                "workplan_sha256":wsha,
                "workplan_contract":w.get("contract"),
                "workplan_roots":w.get("root_ids"),
                "commit_path":c["path"],
                "commit_sha256":csha,
                "commit_contract":c.get("contract"),
                "commit_roots":c.get("root_ids"),
                "explicit_sha_link":bool(explicit),
                "exact_missing_root_partition":bool(exact),
                "commit_exactly_once_backup_status":c.get("exactly_once_backup_status"),
                "commit_next_wave_status":c.get("next_wave_status"),
            })
candidate_pairs=candidate_pairs[:40]

# Static evidence for supported partition semantics.
inventory_source="\n\n".join(x["source"] for x in inventory_functions)
partition_support={
    "cli_backed_root_workplan_present":
        any("--backed-root-workplan" in x["args"] for x in cli_args),
    "cli_backed_root_commit_present":
        any("--backed-root-commit" in x["args"] for x in cli_args),
    "primary_exact_match_required_without_backed":
        "set(primary) != wave_root_ids" in inventory_source,
    "backed_mode_branch_present":
        ("backed_workplan is None" in inventory_source
         and "backed_commit is None" in inventory_source),
    "union_or_partition_logic_present":
        any(tok in inventory_source for tok in (
            "set(primary) |",
            "| set(backed",
            "wave_root_ids -",
            "primary_roots |",
            "backed_root_ids",
        )),
}

# The exact original snapshot binding proven by R10_R1.
snapshot_path=P/"cache/interleaved_mcts_tree_snapshots"/f"{selected_snapshot}.json"
snapshot=load_obj(snapshot_path)
snapshot_workplan_sha=snapshot.get("search_workplan_sha256")
snapshot_checkpoint=snapshot.get("checkpoint_sha256")

original_workplan_sha=original_workplan_path.stem
original_wave_sha=original_wave_path.stem

source_binding_preserved=(
    snapshot_workplan_sha==original_workplan_sha
)

# Classification: do not claim route ready unless static support exists and a
# backed pair is actually resolved.
if (
    partition_support["cli_backed_root_workplan_present"]
    and partition_support["cli_backed_root_commit_present"]
    and partition_support["backed_mode_branch_present"]
    and candidate_pairs
):
    classification="SUPPORTED_BACKED_ROOT_PARTITION_ROUTE_AND_CANDIDATE_PAIR_RESOLVED"
elif (
    partition_support["cli_backed_root_workplan_present"]
    and partition_support["cli_backed_root_commit_present"]
    and partition_support["backed_mode_branch_present"]
):
    classification="SUPPORTED_BACKED_ROOT_PARTITION_ROUTE_PRESENT_BUT_ARTIFACT_PAIR_NOT_YET_RESOLVED"
else:
    classification="BACKED_ROOT_PARTITION_ROUTE_NOT_YET_PROVEN_FROM_ENTRYPOINT"

result={
    "contract":"r46-r13-r2-r11-backed-root-original-provenance-route-audit-v1",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "source_snapshot_search_workplan_sha256":snapshot_workplan_sha,
    "source_snapshot_checkpoint_sha256":snapshot_checkpoint,
    "original_wave_path":str(original_wave_path),
    "original_wave_sha256":original_wave_sha,
    "original_wave_root_ids":sorted(wave_roots),
    "original_workplan_path":str(original_workplan_path),
    "original_workplan_sha256":original_workplan_sha,
    "original_workplan_root_ids":sorted(primary_roots),
    "source_snapshot_original_workplan_binding_preserved":source_binding_preserved,
    "missing_wave_roots_from_primary_workplan":missing_roots,
    "missing_root_count":len(missing_roots),
    "extra_primary_roots_not_in_wave":extra_primary_roots,
    "cli_backed_root_arguments":cli_args,
    "runtime_contract_constants":runtime_contract_constants,
    "backed_contract_symbol_names":backed_contract_symbol_names,
    "inventory_functions":inventory_functions,
    "backed_surfaces":backed_surfaces,
    "partition_support":partition_support,
    "candidate_artifacts":candidate_artifacts,
    "candidate_pairs":candidate_pairs,
    "candidate_pair_count":len(candidate_pairs),
    "production_code_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "native_backup_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+str(d["classification"]))
print("SELECTED_ROOT_ID="+str(d["selected_root_id"]))
print("SELECTED_SNAPSHOT_SHA256="+str(d["selected_snapshot_sha256"]))
print("SOURCE_SNAPSHOT_SEARCH_WORKPLAN_SHA256="+str(d["source_snapshot_search_workplan_sha256"]))
print("ORIGINAL_WORKPLAN_SHA256="+str(d["original_workplan_sha256"]))
print("ORIGINAL_WAVE_SHA256="+str(d["original_wave_sha256"]))
print("SOURCE_SNAPSHOT_ORIGINAL_WORKPLAN_BINDING_PRESERVED="+str(bool(d["source_snapshot_original_workplan_binding_preserved"])).lower())
print("ORIGINAL_WAVE_ROOT_COUNT="+str(len(d["original_wave_root_ids"])))
print("ORIGINAL_WORKPLAN_ROOT_COUNT="+str(len(d["original_workplan_root_ids"])))
print("MISSING_ROOT_COUNT="+str(d["missing_root_count"]))
print("MISSING_ROOT_IDS="+",".join(d["missing_wave_roots_from_primary_workplan"]))
print("EXTRA_PRIMARY_ROOT_COUNT="+str(len(d["extra_primary_roots_not_in_wave"])))
print("EXTRA_PRIMARY_ROOT_IDS="+",".join(d["extra_primary_roots_not_in_wave"]))
print("CANDIDATE_PAIR_COUNT="+str(d["candidate_pair_count"]))

for key,value in sorted(d["partition_support"].items()):
    print("PARTITION_SUPPORT %s=%s"%(key,str(bool(value)).lower()))

for row in d["cli_backed_root_arguments"]:
    print(
        "BACKED_CLI "
        f"line={row['line']} "
        f"args={','.join(map(str,row['args']))} "
        f"kwargs={json.dumps(row['kwargs'],sort_keys=True,separators=(',',':'))}"
    )

for name,value in sorted(d["runtime_contract_constants"].items()):
    print(f"RUNTIME_CONTRACT {name}={value}")

for row in d["inventory_functions"]:
    compact=row["source"].replace("\n"," ")
    print(
        "INVENTORY_FUNCTION "
        f"name={row['name']} line={row['line']} source={compact}"
    )

for row in d["candidate_artifacts"][:30]:
    if row["has_backed_root_marker"] or row["covers_all_missing_roots"]:
        print(
            "BACKED_CANDIDATE "
            f"path={row['path']} "
            f"contract={row.get('contract')} "
            f"roots={','.join(row.get('root_ids') or [])} "
            f"covers_missing={str(bool(row.get('covers_all_missing_roots'))).lower()} "
            f"exact_missing={str(bool(row.get('exact_missing_root_set'))).lower()} "
            f"status={row.get('exactly_once_backup_status')} "
            f"next={row.get('next_wave_status')}"
        )

for row in d["candidate_pairs"][:20]:
    print(
        "BACKED_PAIR "
        f"workplan={row['workplan_path']} "
        f"workplan_sha={row.get('workplan_sha256')} "
        f"commit={row['commit_path']} "
        f"commit_sha={row.get('commit_sha256')} "
        f"explicit_link={str(bool(row['explicit_sha_link'])).lower()} "
        f"exact_missing_partition={str(bool(row['exact_missing_root_partition'])).lower()} "
        f"status={row.get('commit_exactly_once_backup_status')} "
        f"next={row.get('commit_next_wave_status')}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
MISSING="$(
  grep '^MISSING_ROOT_COUNT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
PAIR_COUNT="$(
  grep '^CANDIDATE_PAIR_COUNT=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R11_BACKED_ROOT_ORIGINAL_PROVENANCE_ROUTE_AUDITED_READ_ONLY"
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

  echo "ROUTE_CLASSIFICATION=$CLASSIFICATION"
  echo "MISSING_ROOT_COUNT=$MISSING"
  echo "CANDIDATE_PAIR_COUNT=$PAIR_COUNT"

  grep -E \
'^(SELECTED_ROOT_ID|SELECTED_SNAPSHOT_SHA256|SOURCE_SNAPSHOT_SEARCH_WORKPLAN_SHA256|ORIGINAL_WORKPLAN_SHA256|ORIGINAL_WAVE_SHA256|SOURCE_SNAPSHOT_ORIGINAL_WORKPLAN_BINDING_PRESERVED|ORIGINAL_WAVE_ROOT_COUNT|ORIGINAL_WORKPLAN_ROOT_COUNT|MISSING_ROOT_IDS|EXTRA_PRIMARY_ROOT_COUNT|EXTRA_PRIMARY_ROOT_IDS|PARTITION_SUPPORT|BACKED_CLI|RUNTIME_CONTRACT|BACKED_CANDIDATE|BACKED_PAIR)' \
    "$DETAILS" || true

  if [ "$CLASSIFICATION" = "SUPPORTED_BACKED_ROOT_PARTITION_ROUTE_AND_CANDIDATE_PAIR_RESOLVED" ]; then
    echo "R46_R13_R2_ORIGINAL_PROVENANCE_BACKED_ROUTE_INPUT_READY=true"
    echo "NEXT=R46_R13_R2_R12_PREFLIGHT_ORIGINAL_WORKPLAN_WAVE_WITH_RESOLVED_BACKED_ROOT_PAIR_AND_SINGLE_EVENT_TERMINAL_NO_WRITE"
  elif [ "$CLASSIFICATION" = "SUPPORTED_BACKED_ROOT_PARTITION_ROUTE_PRESENT_BUT_ARTIFACT_PAIR_NOT_YET_RESOLVED" ]; then
    echo "R46_R13_R2_ORIGINAL_PROVENANCE_BACKED_ROUTE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R11_R1_RESOLVE_EXACT_BACKED_ROOT_WORKPLAN_AND_COMMIT_ARTIFACTS_FOR_MISSING_ROOTS"
  else
    echo "R46_R13_R2_ORIGINAL_PROVENANCE_BACKED_ROUTE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R11_R1_AUDIT_IMPORTED_BACKED_ROOT_PARTITION_IMPLEMENTATION"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R11_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
