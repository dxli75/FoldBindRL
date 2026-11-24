#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_childless_expanded_poison_origin_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_poison_origin.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  local pattern="$1"
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$pattern" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

LATEST_R226="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R6_replay_restored_root_encoder_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"

[ -n "${LATEST_R226:-}" ] && [ -d "$LATEST_R226" ] \
  || fail 2 "R46_R14_R4_R3_R2_R2_R6_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

R226_REPORT="$LATEST_R226/r46_r14_r4_r3_r2_r2_r1_restored_root_encoder.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

RESUMABLE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in "$R226_REPORT" "$PERSIST_REPORT" "$RESUMABLE" "$EXECUTOR" "$SNAPSHOT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R226_REPORT" "$PERSIST_REPORT" \
  "$RESUMABLE" "$EXECUTOR" "$SNAPSHOT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R226_REPORT=pathlib.Path(sys.argv[2]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[3]).resolve()
RESUMABLE=pathlib.Path(sys.argv[4]).resolve()
EXECUTOR=pathlib.Path(sys.argv[5]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[6]).resolve()

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def source_segment(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def parent_map(tree):
    out={}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[child]=parent
    return out

def enclosing_function(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enclosing_class(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.ClassDef):
            return cur
    return None

def enclosing_ifs(node,pmap,source):
    rows=[]
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.If):
            rows.append({
                "line":cur.lineno,
                "test":source_segment(source,cur.test),
            })
    return rows

def get_function(tree,name):
    return next(
        (
            node for node in ast.walk(tree)
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==name
        ),
        None,
    )

def node_records(document):
    nodes=document.get("nodes")
    if isinstance(nodes,list):
        return [x for x in nodes if isinstance(x,dict)]
    if isinstance(nodes,dict):
        return [x for x in nodes.values() if isinstance(x,dict)]
    return []

def find_root_node(document):
    rows=node_records(document)
    roots=[
        row for row in rows
        if row.get("parent_node_id") in (None,"","None","null")
    ]
    if len(roots)==1:
        return roots[0]
    zero=[
        row for row in rows
        if isinstance(row.get("mutation_history"),list)
        and len(row["mutation_history"])==0
    ]
    return zero[0] if len(zero)==1 else None

def child_count(row):
    for key in ("children","child_action_keys","child_node_ids"):
        value=row.get(key)
        if isinstance(value,(list,dict)):
            return len(value)
    return None

def state_summary(path:pathlib.Path,document:dict,root_id:str):
    root=find_root_node(document)
    if root is None:
        return None
    # Strong root identity: accept explicit root_id in document/root, otherwise
    # use caller's root_id only for files found in the latest snapshot's directory.
    explicit=(
        str(document.get("root_id",""))==root_id
        or str(root.get("root_id",""))==root_id
    )
    return {
        "path":str(path),
        "sha256":sha(path),
        "mtime_ns":path.stat().st_mtime_ns,
        "explicit_root_id":explicit,
        "wave_index":document.get("wave_index"),
        "run_id":document.get("run_id"),
        "cycle_id":document.get("cycle_id"),
        "snapshot_fingerprint":document.get("snapshot_fingerprint"),
        "search_workplan_sha256":document.get("search_workplan_sha256"),
        "checkpoint_sha256":document.get("checkpoint_sha256"),
        "node_count":len(node_records(document)),
        "expanded":bool(root.get("expanded",False)),
        "child_count":child_count(root),
        "visits":root.get("visits"),
        "value_sum":root.get("value_sum"),
        "cached_value":root.get("cached_value"),
        "remaining_budget":root.get("remaining_budget"),
        "mutation_history_count":(
            len(root.get("mutation_history") or [])
            if isinstance(root.get("mutation_history"),list)
            else None
        ),
        "sequence":root.get("sequence"),
        "root_record":root,
    }

def scan_snapshot_history(current_path:pathlib.Path,root_id:str):
    candidate_dirs=[]
    parent=current_path.parent
    for directory in (parent,parent.parent):
        if directory.is_dir():
            candidate_dirs.append(directory)

    # Add likely snapshot/cache directories but avoid broad project-wide parse.
    cache=P/"cache"
    if cache.is_dir():
        for directory in cache.iterdir():
            if not directory.is_dir():
                continue
            low=directory.name.lower()
            if any(token in low for token in ("snapshot","tree","interleaved","puct")):
                candidate_dirs.append(directory)

    unique_dirs=[]
    seen=set()
    for directory in candidate_dirs:
        resolved=directory.resolve()
        if resolved in seen:
            continue
        seen.add(resolved)
        unique_dirs.append(resolved)

    candidates=[]
    file_seen=set()
    for directory in unique_dirs:
        # bounded recursive scan
        count=0
        iterator=directory.rglob("*.json") if directory!=parent.parent else directory.glob("*.json")
        for path in iterator:
            if count>=20000:
                break
            count+=1
            try:
                resolved=path.resolve()
                if resolved in file_seen:
                    continue
                file_seen.add(resolved)
                if path.stat().st_size>30_000_000:
                    continue
                text=path.read_text(encoding="utf-8",errors="ignore")
                # cheap prefilter: latest snapshot directory can omit explicit root id,
                # but other directories must mention root_id or look like same contract.
                if root_id not in text and '"snapshot_fingerprint"' not in text:
                    continue
                document=json.loads(text)
                if not isinstance(document,dict):
                    continue
                if "nodes" not in document or "snapshot_fingerprint" not in document:
                    continue
                summary=state_summary(path,document,root_id)
                if summary is None:
                    continue
                # For foreign directories require explicit root identity or exact root sequence
                # will be checked later.
                candidates.append(summary)
            except Exception:
                continue
    return candidates

def exact_history(current_summary,hits):
    seq=current_summary.get("sequence")
    filtered=[]
    for row in hits:
        if row["path"]==current_summary["path"]:
            filtered.append(row)
            continue
        same_seq=(
            isinstance(seq,str)
            and row.get("sequence")==seq
        )
        if row["explicit_root_id"] or same_seq:
            filtered.append(row)

    # de-duplicate by snapshot fingerprint or file sha
    unique={}
    for row in filtered:
        key=row.get("snapshot_fingerprint") or row["sha256"]
        unique.setdefault(key,row)
    rows=list(unique.values())

    def order_key(row):
        wave=row.get("wave_index")
        try:
            wave_int=int(wave)
        except Exception:
            wave_int=-1
        return (wave_int,row["mtime_ns"],row["path"])
    rows.sort(key=order_key)
    return rows

def transition_analysis(history):
    first_poison=None
    previous=None
    for idx,row in enumerate(history):
        poisoned=(
            row["expanded"] is True
            and row["child_count"]==0
        )
        if poisoned:
            first_poison=row
            previous=history[idx-1] if idx>0 else None
            break
    return {
        "first_poison":first_poison,
        "previous":previous,
        "transition_proven":(
            first_poison is not None
            and previous is not None
            and not (
                previous["expanded"] is True
                and previous["child_count"]==0
            )
        ),
    }

def write_sites(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    pmap=parent_map(tree)
    lines=source.splitlines()
    rows=[]
    for node in ast.walk(tree):
        hit=False
        target_text=None
        value_text=None
        kind=None

        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            for target in targets:
                text=source_segment(source,target)
                if text.endswith(".expanded"):
                    hit=True
                    target_text=text
                    value_text=None if node.value is None else source_segment(source,node.value)
                    kind="ASSIGN"
        elif isinstance(node,ast.keyword) and node.arg=="expanded":
            hit=True
            target_text="expanded"
            value_text=source_segment(source,node.value)
            kind="CONSTRUCTOR_KEYWORD"

        if not hit:
            continue

        fn=enclosing_function(node,pmap)
        cls=enclosing_class(node,pmap)
        start=max(1,node.lineno-7)
        end=min(len(lines),getattr(node,"end_lineno",node.lineno)+8)
        excerpt="\n".join(
            f"{lineno}:{lines[lineno-1]}"
            for lineno in range(start,end+1)
        )
        rows.append({
            "path":str(path),
            "line":node.lineno,
            "kind":kind,
            "class":None if cls is None else cls.name,
            "function":None if fn is None else fn.name,
            "target":target_text,
            "value":value_text,
            "conditions":enclosing_ifs(node,pmap,source),
            "excerpt":excerpt,
        })
    return rows

def fallback_branches(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    pmap=parent_map(tree)
    lines=source.splitlines()
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,ast.If):
            continue
        test=source_segment(source,node.test)
        body="\n".join(source_segment(source,x) for x in node.body)
        if (
            "expanded" in test
            and "children" in test
        ) or "INHERITED_TERMINAL_FALLBACK" in body:
            fn=enclosing_function(node,pmap)
            start=max(1,node.lineno-5)
            end=min(len(lines),getattr(node,"end_lineno",node.lineno)+12)
            excerpt="\n".join(
                f"{lineno}:{lines[lineno-1]}"
                for lineno in range(start,end+1)
            )
            rows.append({
                "path":str(path),
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "test":test,
                "body":body[:8000],
                "excerpt":excerpt,
            })
    return rows

def function_source(function_path:pathlib.Path,name:str):
    source=function_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    fn=get_function(tree,name)
    return None if fn is None else {
        "path":str(function_path),
        "line":fn.lineno,
        "source":source_segment(source,fn)[:30000],
    }

r226=obj(R226_REPORT)
persist=obj(PERSIST_REPORT)

if r226.get("classification")!="STALE_CHILDLESS_EXPANDED_POISON_STATE_ROOT_CAUSE_PROVEN":
    raise RuntimeError(
        "R2_R2_R6 classification differs: "
        +str(r226.get("classification"))
    )
checks=r226.get("checks") or {}
required_checks=(
    "restored_root_encoder_replay_exact_10",
    "dead_childless_expanded",
    "dead_static_effective_positive",
    "dead_encoder_all_non_none",
    "working_encoder_all_non_none",
    "persistent_provider_cache_unchanged",
)
for key in required_checks:
    if checks.get(key) is not True:
        raise RuntimeError(f"R2_R2_R6 required check false: {key}")

root_results=r226.get("root_results") or {}
dead_roots=sorted(
    root for root,row in root_results.items()
    if row.get("group")=="DEAD"
)
working_roots=sorted(
    root for root,row in root_results.items()
    if row.get("group")=="WORKING"
)
if len(dead_roots)!=4 or len(working_roots)!=6:
    raise RuntimeError("dead/working root partition differs")

latest=persist.get("latest_snapshot_by_root") or {}

history_by_root={}
transitions={}
for root in dead_roots:
    result=root_results[root]
    current_path=pathlib.Path(result["snapshot_path"]).resolve()
    current_document=obj(current_path)
    current=state_summary(current_path,current_document,root)
    if current is None:
        raise RuntimeError(f"current snapshot root node unresolved: {root}")
    hits=scan_snapshot_history(current_path,root)
    history=exact_history(current,hits)
    history_by_root[root]=history
    transitions[root]=transition_analysis(history)

# Exact production write sites.
all_write_sites=[]
for path in (RESUMABLE,EXECUTOR,SNAPSHOT):
    all_write_sites.extend(write_sites(path))

resumable_sites=[
    row for row in all_write_sites
    if row["path"]==str(RESUMABLE)
]
executor_sites=[
    row for row in all_write_sites
    if row["path"]==str(EXECUTOR)
]
snapshot_sites=[
    row for row in all_write_sites
    if row["path"]==str(SNAPSHOT)
]

sample_none_sites=[
    row for row in resumable_sites
    if any("sample is None" in cond["test"] for cond in row["conditions"])
    and row["value"] in {"True","bool(True)"}
]

childless_fallback=fallback_branches(RESUMABLE)

expand_source=function_source(EXECUTOR,"expand")
snapshot_tree_source=function_source(SNAPSHOT,"snapshot_tree")
restore_tree_source=function_source(SNAPSHOT,"restore_tree")
execute_wave_source=function_source(RESUMABLE,"execute_resumable_search_wave")

# Determine whether another active producer can set expanded=True before children exist.
# We do not assume uniqueness unless source evidence supports it.
true_write_sites=[
    row for row in all_write_sites
    if row["value"] in {"True","bool(True)"}
]
false_write_sites=[
    row for row in all_write_sites
    if row["value"] in {"False","bool(False)"}
]

history_transition_count=sum(
    1 for row in transitions.values()
    if row["transition_proven"]
)
history_first_poison_count=sum(
    1 for row in transitions.values()
    if row["first_poison"] is not None
)

sample_none_writer_found=bool(sample_none_sites)
fallback_guard_found=bool(childless_fallback)

# Static contract marker: sample=None path explicitly writes expanded=True,
# while the next simulations are intercepted by childless-expanded fallback.
poison_contract_proven=(
    sample_none_writer_found
    and fallback_guard_found
)

# Repair contract recommendation. We deliberately do NOT patch here.
repair_requirements=[
    "Do not use expanded=True alone to encode permanent search exhaustion.",
    "A childless expanded node with remaining_budget>0 must be distinguishable from a true terminal/exhausted node.",
    "A retryable childless-expanded node must be allowed to re-run the production encoder before INHERITED_TERMINAL_FALLBACK.",
    "Exactly-once terminal backup identity and already-backed terminal events must remain unchanged.",
    "Existing nodes with children must never be reset or re-expanded.",
    "Retry must not erase visits, value_sum, cached terminal evidence, or mutation history.",
    "Snapshot/restore must persist any new exhaustion/retry disposition explicitly if the repair introduces one.",
    "The repair must include a regression test reproducing expanded=True, children=0, budget>0, encoder-now-non-None.",
]

if poison_contract_proven and history_transition_count==4:
    classification=(
        "FIRST_POISON_TRANSITION_HISTORY_AND_SAMPLE_NONE_CHILDLESS_"
        "EXPANDED_WRITE_CONTRACT_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R1_PATCH_SAFE_CHILDLESS_REEXPANSION_"
        "WITH_EXPLICIT_EXHAUSTION_CONTRACT"
    )
elif poison_contract_proven and history_first_poison_count==4:
    classification=(
        "FIRST_POISON_SNAPSHOT_FOUND_ALL_DEAD_ROOTS_SOURCE_WRITE_"
        "CONTRACT_PROVEN_HISTORY_PREDECESSOR_PARTIAL"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R1_PATCH_SAFE_CHILDLESS_REEXPANSION_"
        "WITH_EXPLICIT_EXHAUSTION_CONTRACT"
    )
elif poison_contract_proven:
    classification=(
        "SAMPLE_NONE_TO_CHILDLESS_EXPANDED_TO_PERMANENT_FALLBACK_"
        "SOURCE_CONTRACT_PROVEN_HISTORY_INCOMPLETE"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R1_PATCH_SAFE_CHILDLESS_REEXPANSION_"
        "WITH_EXPLICIT_EXHAUSTION_CONTRACT"
    )
else:
    classification=(
        "POISON_SOURCE_WRITE_CONTRACT_NOT_UNIQUE_FURTHER_TRACE_REQUIRED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R1_TRACE_ALL_EXPANDED_TRUE_WRITERS"
    )

report={
    "contract":"r46-r14-r4-r3-r3-childless-expanded-poison-origin-v1",
    "audit_mode":"READ_ONLY_POISON_ORIGIN_AND_SAFE_REPAIR_CONTRACT_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "r2_r2_r6_root_cause_proven":True,
        "dead_root_count_4":len(dead_roots)==4,
        "working_root_count_6":len(working_roots)==6,
        "sample_none_expanded_true_writer_found":sample_none_writer_found,
        "childless_expanded_fallback_guard_found":fallback_guard_found,
        "poison_source_contract_proven":poison_contract_proven,
        "first_poison_snapshot_found_all_dead":
            history_first_poison_count==4,
        "pre_poison_to_poison_transition_proven_all_dead":
            history_transition_count==4,
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "dead_root_ids":dead_roots,
    "working_root_ids":working_roots,
    "snapshot_history_by_dead_root":history_by_root,
    "transition_analysis":transitions,
    "expanded_write_sites":all_write_sites,
    "expanded_true_write_sites":true_write_sites,
    "expanded_false_write_sites":false_write_sites,
    "sample_none_expanded_true_sites":sample_none_sites,
    "childless_expanded_fallback_branches":childless_fallback,
    "execute_resumable_search_wave_source":execute_wave_source,
    "packing_tree_expand_source":expand_source,
    "snapshot_tree_source":snapshot_tree_source,
    "restore_tree_source":restore_tree_source,
    "repair_requirements":repair_requirements,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,history in sorted(d["snapshot_history_by_dead_root"].items()):
    print(
        "ROOT_HISTORY "
        f"root_id={root} snapshot_count={len(history)}"
    )
    for row in history[-12:]:
        print(
            "SNAPSHOT_STATE "
            f"root_id={root} wave={row['wave_index']} "
            f"expanded={str(bool(row['expanded'])).lower()} "
            f"children={row['child_count']} visits={row['visits']} "
            f"budget={row['remaining_budget']} "
            f"mutation_history={row['mutation_history_count']} "
            f"sha={row['sha256']}"
        )

for root,row in sorted(d["transition_analysis"].items()):
    first=row["first_poison"]
    prev=row["previous"]
    print(
        "POISON_TRANSITION "
        f"root_id={root} "
        f"transition_proven={str(bool(row['transition_proven'])).lower()} "
        f"prev_sha={None if prev is None else prev['sha256']} "
        f"first_poison_sha={None if first is None else first['sha256']} "
        f"first_poison_wave={None if first is None else first['wave_index']}"
    )

for row in d["sample_none_expanded_true_sites"]:
    conditions=" | ".join(
        f"{item['line']}:{item['test']}"
        for item in row["conditions"]
    )
    print(
        "SAMPLE_NONE_POISON_WRITE "
        f"path={row['path']} line={row['line']} "
        f"function={row['function']} target={row['target']} "
        f"value={row['value']} conditions={conditions}"
    )

for row in d["childless_expanded_fallback_branches"]:
    print(
        "CHILDLESS_FALLBACK "
        f"path={row['path']} line={row['line']} "
        f"function={row['function']} "
        f"test={row['test'].replace(chr(10),' ')[:2600]}"
    )

for row in d["expanded_true_write_sites"]:
    print(
        "EXPANDED_TRUE_WRITE "
        f"path={row['path']} line={row['line']} "
        f"class={row['class']} function={row['function']} "
        f"target={row['target']} value={row['value']}"
    )

for requirement in d["repair_requirements"]:
    print("REPAIR_REQUIREMENT="+requirement)
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R1_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_POISON_ORIGIN_AND_SAFE_REPAIR_CONTRACT_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "PREVIOUS_R4_R3_R3_FAILURE=FUNCTION_SOURCE_PARAMETER_NAME_TYPO"
  echo "FUNCTION_SOURCE_PARAMETER=function_path"

  grep -E \
'^(NEXT_ACTION|CHECK |ROOT_HISTORY |SNAPSHOT_STATE |POISON_TRANSITION |SAMPLE_NONE_POISON_WRITE |CHILDLESS_FALLBACK |EXPANDED_TRUE_WRITE |REPAIR_REQUIREMENT=)' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    FIRST_POISON_TRANSITION_HISTORY_AND_SAMPLE_NONE_CHILDLESS_EXPANDED_WRITE_CONTRACT_PROVEN|FIRST_POISON_SNAPSHOT_FOUND_ALL_DEAD_ROOTS_SOURCE_WRITE_CONTRACT_PROVEN_HISTORY_PREDECESSOR_PARTIAL|SAMPLE_NONE_TO_CHILDLESS_EXPANDED_TO_PERMANENT_FALLBACK_SOURCE_CONTRACT_PROVEN_HISTORY_INCOMPLETE)
      echo "R46_R14_POISON_WRITE_CONTRACT_READY=true"
      echo "NEXT=R46_R14_R4_R3_R3_R2_PATCH_SAFE_CHILDLESS_REEXPANSION_WITH_EXPLICIT_EXHAUSTION_CONTRACT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R1_STATUS=PASS_REPAIR_READY"
      ;;
    *)
      echo "R46_R14_POISON_WRITE_CONTRACT_READY=false"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R1_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
