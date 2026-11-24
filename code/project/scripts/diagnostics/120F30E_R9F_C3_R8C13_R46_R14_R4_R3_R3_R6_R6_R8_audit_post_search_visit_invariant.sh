#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R8"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_post_search_visit_invariant_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r8_visit_invariant.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r6_r8_details.txt"

FAILED_COMMAND_SHA="2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739"
FAILED_GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$FAILED_COMMAND_SHA"
FAIL_REASON="wave did not start from post-backup visits"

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

RUN_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7_execute_snapshot_bound_gpu3_canary_*'
)"
FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R6_patch_snapshot_binding_and_freeze_*'
)"

[ -n "${RUN_DIR:-}" ] && [ -d "$RUN_DIR" ] || fail 2 "R6_R6_R7_RUN_DIR_NOT_FOUND"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] || fail 2 "R6_R6_R6_FREEZE_DIR_NOT_FOUND"

RUN_LOG="$RUN_DIR/snapshot_bound_gpu3_canary.log"
PRESTATE="$RUN_DIR/pre_execution_state.json"
STARTED="$FAILED_GUARD/started.json"
FINISHED="$FAILED_GUARD/finished.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_snapshot_binding_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_snapshot_binding_gpu3_canary_command.sh"

WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_binding_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$RUN_LOG" "$PRESTATE" "$STARTED" "$FINISHED" \
         "$FREEZE_MANIFEST" "$COMMAND" "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

OBSERVED_COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
[ "$OBSERVED_COMMAND_SHA" = "$FAILED_COMMAND_SHA" ] \
  || fail 2 "FAILED_COMMAND_SHA_DIFFERS:$OBSERVED_COMMAND_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$RUN_DIR" "$RUN_LOG" "$PRESTATE" \
  "$STARTED" "$FINISHED" "$FREEZE_MANIFEST" "$COMMAND" \
  "$WRAPPER" "$FORMAL_RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import datetime
import hashlib
import json
import os
import pathlib
import re
import shlex
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
RUN_DIR=pathlib.Path(sys.argv[2]).resolve()
RUN_LOG=pathlib.Path(sys.argv[3]).resolve()
PRESTATE=pathlib.Path(sys.argv[4]).resolve()
STARTED=pathlib.Path(sys.argv[5]).resolve()
FINISHED=pathlib.Path(sys.argv[6]).resolve()
FREEZE_MANIFEST=pathlib.Path(sys.argv[7]).resolve()
COMMAND=pathlib.Path(sys.argv[8]).resolve()
WRAPPER=pathlib.Path(sys.argv[9]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[10]).resolve()

FAILED_COMMAND_SHA="2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739"
FAIL_REASON="wave did not start from post-backup visits"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_shell(path:pathlib.Path):
    raw=path.read_text(encoding="utf-8",errors="ignore")
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    statements=[]
    for line in joined.splitlines():
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        statements.append(shlex.split(stripped,comments=True,posix=True))
    return raw,statements

def parse_options(tokens:list[str], start:int):
    out={}
    i=start
    while i<len(tokens):
        token=tokens[i]
        if token.startswith("--"):
            if "=" in token:
                key,value=token.split("=",1)
                out[key]=value
            elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
                out[token]=tokens[i+1]
                i+=1
            else:
                out[token]=True
        i+=1
    return out

def iso_ns(value:str)->int:
    return int(datetime.datetime.fromisoformat(value).timestamp()*1_000_000_000)

def iter_python_sources():
    seen=set()
    for root in (P/"src"/"foldbindrl", P/"scripts"):
        if not root.is_dir():
            continue
        for path in root.rglob("*.py"):
            path=path.resolve()
            if path in seen:
                continue
            seen.add(path)
            yield path

def exact_reason_sites():
    rows=[]
    for path in iter_python_sources():
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if FAIL_REASON not in source:
            continue
        try:
            tree=ast.parse(source)
        except Exception:
            continue

        parent={}
        for p in ast.walk(tree):
            for child in ast.iter_child_nodes(p):
                parent[child]=p

        def seg(node):
            try:
                return ast.get_source_segment(source,node) or ast.unparse(node)
            except Exception:
                return ""

        lines=source.splitlines()
        for node in ast.walk(tree):
            if not (
                isinstance(node,ast.Constant)
                and isinstance(node.value,str)
                and node.value==FAIL_REASON
            ):
                continue

            cur=node
            fn=None
            conditions=[]
            while cur in parent:
                cur=parent[cur]
                if isinstance(cur,ast.If):
                    conditions.append({
                        "line":cur.lineno,
                        "test":seg(cur.test),
                    })
                if fn is None and isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    fn=cur.name

            stmt=node
            while stmt in parent and not isinstance(
                parent[stmt],
                (ast.Raise,ast.Return,ast.Expr,ast.Assign,ast.AnnAssign),
            ):
                stmt=parent[stmt]
            if stmt in parent:
                stmt=parent[stmt]

            line=getattr(stmt,"lineno",node.lineno)
            end=getattr(stmt,"end_lineno",node.lineno)
            rows.append({
                "path":str(path),
                "sha256":sha(path),
                "line":line,
                "function":fn,
                "statement":seg(stmt),
                "conditions":conditions,
                "excerpt":"\n".join(
                    f"{i}:{lines[i-1]}"
                    for i in range(
                        max(1,line-16),
                        min(len(lines),end+20)+1,
                    )
                ),
            })
    return rows

def wrapper_control_flow(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")
    lines=source.splitlines()

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    main=next(
        (
            node for node in tree.body
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name=="main"
        ),
        None,
    )
    if main is None:
        raise RuntimeError("wrapper main() not found")

    result_assignments=[]
    fail_raises=[]
    wave_writers=[]
    continuation_writers=[]
    core_input_count_assignments=[]
    committed_assignments=[]
    tree_restore_calls=[]

    for node in ast.walk(main):
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            target_names=[]
            for target in targets:
                try:
                    target_names.append(ast.unparse(target))
                except Exception:
                    pass
            value_text=seg(node.value) if getattr(node,"value",None) is not None else ""

            if "result" in target_names and "execute_resumable_search_wave(" in value_text:
                result_assignments.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":seg(node),
                })
            if "committed" in target_names and "validate_continuation_sources(" in value_text:
                committed_assignments.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":seg(node),
                })
            if "tree" in target_names and "restore_tree(" in value_text:
                tree_restore_calls.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":seg(node),
                })

            # Catch the core dict assignment carrying input_root_visit_counts.
            full=seg(node)
            if "input_root_visit_counts" in full:
                core_input_count_assignments.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":full,
                })

        elif isinstance(node,ast.Raise):
            text=seg(node)
            if FAIL_REASON in text:
                # find immediately enclosing if via manual source-line scan below
                fail_raises.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":text,
                })
        elif isinstance(node,ast.Call):
            text=seg(node)
            if "write_interleaved_wave_artifacts" in text:
                wave_writers.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":text,
                })
            if (
                "_write(" in text
                or "interleaved_mcts_continuations" in text
            ) and "interleaved_mcts_continuations" in source[
                max(0, sum(len(x)+1 for x in lines[:max(0,node.lineno-3)])):
            ]:
                # Refine below by line context to avoid broad false positives.
                pass

    # Exact reason condition + parent relation.
    parent={}
    for p in ast.walk(main):
        for child in ast.iter_child_nodes(p):
            parent[child]=p

    fail_details=[]
    for node in ast.walk(main):
        if not isinstance(node,ast.Raise) or FAIL_REASON not in seg(node):
            continue
        cur=node
        ifs=[]
        while cur in parent:
            cur=parent[cur]
            if isinstance(cur,ast.If):
                ifs.append({
                    "line":cur.lineno,
                    "end_line":cur.end_lineno,
                    "test":seg(cur.test),
                })
            if cur is main:
                break
        condition=ifs[0] if ifs else None
        condition_names=sorted({
            n.id for n in ast.walk(
                next(
                    (
                        x for x in ast.walk(main)
                        if isinstance(x,ast.If)
                        and condition is not None
                        and x.lineno==condition["line"]
                    ),
                    ast.Constant(value=True),
                )
            )
            if isinstance(n,ast.Name) and isinstance(n.ctx,ast.Load)
        })
        fail_details.append({
            "line":node.lineno,
            "text":seg(node),
            "condition":condition,
            "condition_names":condition_names,
        })

    # Line-based persistence writer trace is more robust for helper `_write`.
    persistence=[]
    for i,line in enumerate(lines,1):
        if (
            "write_interleaved_wave_artifacts" in line
            or "interleaved_mcts_continuations" in line
            or "artifact_sha256" in line and "_write" in line
        ):
            persistence.append({
                "line":i,
                "text":line.strip(),
            })

    return {
        "path":str(path),
        "sha256":sha(path),
        "result_assignments":result_assignments,
        "committed_assignments":committed_assignments,
        "tree_restore_calls":tree_restore_calls,
        "fail_details":fail_details,
        "wave_writer_calls":wave_writers,
        "persistence_lines":persistence,
        "core_input_root_visit_count_assignments":core_input_count_assignments,
    }

def visit_evidence_from_json(path:pathlib.Path, root_ids:set[str]):
    try:
        document=obj(path)
    except Exception:
        return []

    rows=[]
    def walk(value:Any, loc:str):
        if isinstance(value,dict):
            root=None
            for key in ("root_id","root_sha256","root"):
                if value.get(key) is not None and str(value.get(key)) in root_ids:
                    root=str(value.get(key))
                    break
            if root is not None:
                visit_fields={
                    str(k):v for k,v in value.items()
                    if "visit" in str(k).lower()
                    and isinstance(v,(int,float,str))
                }
                if visit_fields:
                    rows.append({
                        "root_id":root,
                        "location":loc,
                        "visit_fields":visit_fields,
                    })
            for key,child in value.items():
                if isinstance(child,(dict,list)):
                    walk(child, f"{loc}.{key}" if loc else str(key))
        elif isinstance(value,list):
            for idx,child in enumerate(value):
                if isinstance(child,(dict,list)):
                    walk(child,f"{loc}[{idx}]")
    walk(document,"")
    return rows

started=obj(STARTED)
finished=obj(FINISHED)
pre=obj(PRESTATE)
freeze=obj(FREEZE_MANIFEST)

if sha(COMMAND)!=FAILED_COMMAND_SHA:
    raise RuntimeError("failed command SHA differs")
if finished.get("status")!="FAILED" or int(finished.get("return_code",-1))!=1:
    raise RuntimeError("failed guard state differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")
if int(pre.get("root_count",-1))!=10:
    raise RuntimeError("prestate root count differs")

# Exact wrapper FAIL JSON.
fail_rows=[]
for idx,line in enumerate(RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines(),1):
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fail_rows.append({"line":idx,"value":value})
if len(fail_rows)!=1 or fail_rows[0]["value"].get("reason")!=FAIL_REASON:
    raise RuntimeError("exact visit-invariant FAIL JSON differs")

raw,statements=parse_shell(COMMAND)
exec_rows=[x for x in statements if x and x[0]=="exec"]
if len(exec_rows)!=1:
    raise RuntimeError("exec statement count differs")
options=parse_options(exec_rows[0],3)

reason_sites=exact_reason_sites()
wrapper_flow=wrapper_control_flow(WRAPPER)

if len(wrapper_flow["result_assignments"])!=1:
    raise RuntimeError(
        f"execute result assignment count={len(wrapper_flow['result_assignments'])}"
    )
if len(wrapper_flow["fail_details"])!=1:
    raise RuntimeError(
        f"visit invariant fail site count={len(wrapper_flow['fail_details'])}"
    )

execute_line=wrapper_flow["result_assignments"][0]["line"]
fail_line=wrapper_flow["fail_details"][0]["line"]
fail_condition=wrapper_flow["fail_details"][0].get("condition") or {}
fail_condition_text=str(fail_condition.get("test",""))
condition_names=set(wrapper_flow["fail_details"][0].get("condition_names") or [])

# Writer minimum line after search.
writer_lines=sorted({
    int(row["line"])
    for row in (
        wrapper_flow["wave_writer_calls"] + wrapper_flow["persistence_lines"]
    )
    if isinstance(row.get("line"),int)
})
first_writer_after_fail=next((x for x in writer_lines if x>fail_line),None)

# The failure can only be emitted after search if result is assigned earlier and
# the invariant references `result` (directly or through a comprehension).
search_definitely_executed_before_failure=(
    execute_line < fail_line
    and (
        "result" in fail_condition_text
        or "result" in condition_names
    )
)
failure_before_persistence=(
    first_writer_after_fail is not None
    and fail_line < first_writer_after_fail
)

# Inspect all command-bound JSON artifacts for visit-count evidence.
root_ids=set(pre["roots"])
json_args=[]
for key,value in options.items():
    if not isinstance(value,str) or not value.startswith("/"):
        continue
    path=pathlib.Path(value)
    if path.is_file() and path.suffix.lower()==".json":
        json_args.append({
            "option":key,
            "path":str(path.resolve()),
            "sha256":sha(path),
        })

visit_evidence=[]
for row in json_args:
    path=pathlib.Path(row["path"])
    for ev in visit_evidence_from_json(path,root_ids):
        visit_evidence.append({
            "source_option":row["option"],
            "source_path":row["path"],
            **ev,
        })

# Root-by-root latest-snapshot starting visits.
pre_visits={
    root:int(row["visits"])
    for root,row in pre["roots"].items()
}

# Collect plausible legacy/post-backup visit values from command-bound JSON.
legacy_candidates=defaultdict(list)
for ev in visit_evidence:
    for key,value in ev["visit_fields"].items():
        try:
            number=int(value)
        except Exception:
            continue
        legacy_candidates[ev["root_id"]].append({
            "field":key,
            "value":number,
            "source_option":ev["source_option"],
            "source_path":ev["source_path"],
            "location":ev["location"],
        })

root_visit_comparison={}
for root in sorted(root_ids):
    current=pre_visits[root]
    candidates=legacy_candidates.get(root,[])
    distinct=sorted(set(x["value"] for x in candidates))
    lower=sorted(x for x in distinct if x<current)
    equal=sorted(x for x in distinct if x==current)
    higher=sorted(x for x in distinct if x>current)
    root_visit_comparison[root]={
        "latest_snapshot_start_visits":current,
        "candidate_distinct_visit_values":distinct,
        "lower_than_latest":lower,
        "equal_to_latest":equal,
        "higher_than_latest":higher,
        "evidence":candidates,
    }

# Look specifically for source text proving the invariant uses committed
# post-backup counts rather than latest restored snapshot counts.
condition_uses_committed=(
    "committed" in fail_condition_text
    or any("committed" in x["text"] for x in wrapper_flow["core_input_root_visit_count_assignments"])
)
condition_uses_result="result" in fail_condition_text

core_uses_committed=any(
    "committed" in x["text"]
    for x in wrapper_flow["core_input_root_visit_count_assignments"]
)

# Search execution window for partial persisted artifacts. Diagnostic/guard
# files are excluded; any cache/model artifact is reported.
start_ns=iso_ns(started["started_at_utc"])-2_000_000_000
finish_ns=iso_ns(finished["finished_at_utc"])+2_000_000_000
scan_roots=[P/"cache",P/"outputs",P/"runs"]
skip={".git","data","resources","__pycache__","node_modules"}
window_files=[]
seen=set()
visited=0

for base in scan_roots:
    if not base.is_dir():
        continue
    for dirpath,dirnames,filenames in os.walk(base):
        dirnames[:]=[d for d in dirnames if d not in skip]
        for filename in filenames:
            visited+=1
            path=(pathlib.Path(dirpath)/filename).resolve()
            if path in seen:
                continue
            seen.add(path)
            try:
                stat=path.stat()
            except OSError:
                continue
            if not (start_ns<=stat.st_mtime_ns<=finish_ns):
                continue

            role="UNKNOWN"
            if path==RUN_LOG.resolve():
                role="RUN_LOG"
            elif path==PRESTATE.resolve():
                role="PRESTATE"
            elif path==STARTED.resolve():
                role="GUARD_STARTED"
            elif path==FINISHED.resolve():
                role="GUARD_FINISHED"
            elif RUN_DIR in path.parents:
                role="CANARY_DIAGNOSTIC"
            elif "r46_r14_execution_guards" in path.parts:
                role="EXECUTION_GUARD"
            elif "interleaved_mcts_continuations" in path.parts:
                role="MCTS_CONTINUATION"
            elif "on_demand_packing_decisions" in path.parts:
                role="ON_DEMAND_PACKING_CACHE"
            elif "snapshot" in path.name.lower() or "mcts" in path.name.lower():
                role="MCTS_SNAPSHOT_OR_ARTIFACT"
            elif "cache" in path.parts:
                role="OTHER_CACHE"
            elif "outputs" in path.parts:
                role="OTHER_OUTPUT"
            elif "runs" in path.parts:
                role="RUN_ARTIFACT"

            rec={
                "path":str(path),
                "role":role,
                "size":stat.st_size,
                "mtime_ns":stat.st_mtime_ns,
            }
            if stat.st_size<=100_000_000:
                try:
                    rec["sha256"]=sha(path)
                except Exception:
                    pass
            if path.suffix.lower()==".json" and stat.st_size<=80_000_000:
                try:
                    doc=obj(path)
                    rec.update({
                        "contract":doc.get("contract"),
                        "status":doc.get("status"),
                        "input_wave_index":doc.get("input_wave_index"),
                        "wave_index":doc.get("wave_index"),
                        "root_count":doc.get("root_count"),
                        "simulations_per_root":doc.get("simulations_per_root"),
                        "total_simulation_count":doc.get("total_simulation_count"),
                    })
                except Exception:
                    pass
            window_files.append(rec)

window_files.sort(key=lambda x:(x["mtime_ns"],x["path"]))
excluded={
    "RUN_LOG","PRESTATE","GUARD_STARTED","GUARD_FINISHED",
    "CANARY_DIAGNOSTIC","EXECUTION_GUARD",
}
partial_real=[x for x in window_files if x["role"] not in excluded]

# Full search for exact wave2->wave3 10x1 continuation.
continuation_dir=P/"cache"/"interleaved_mcts_continuations"
wave3=[]
if continuation_dir.is_dir():
    for path in continuation_dir.glob("*.json"):
        try:
            doc=obj(path)
        except Exception:
            continue
        if (
            int(doc.get("input_wave_index",-1))==2
            and int(doc.get("wave_index",-1))==3
            and int(doc.get("root_count",-1))==10
            and int(doc.get("simulations_per_root",-1))==1
        ):
            wave3.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "total_simulation_count":doc.get("total_simulation_count"),
                "input_root_visit_counts":doc.get("input_root_visit_counts"),
                "output_root_visit_counts":doc.get("output_root_visit_counts"),
            })

# Source snapshots must still be immutable.
source_unchanged={}
for root,row in pre["roots"].items():
    path=pathlib.Path(row["path"]).resolve()
    source_unchanged[root]=path.is_file() and sha(path)==row["sha256"]

# Classification.
if (
    search_definitely_executed_before_failure
    and failure_before_persistence
    and not wave3
):
    if condition_uses_result and (condition_uses_committed or core_uses_committed):
        classification="SEARCH_EXECUTED_IN_MEMORY_LEGACY_POST_BACKUP_VISIT_INVARIANT_REJECTED_LATEST_SNAPSHOT_START"
        next_action="R46_R14_R4_R3_R3_R6_R6_R9_PATCH_CANARY_START_VISIT_AUTHORITY_TO_RESTORED_SNAPSHOT_AND_FREEZE_NEW_FINGERPRINT"
    else:
        classification="SEARCH_EXECUTED_IN_MEMORY_POST_SEARCH_VISIT_INVARIANT_FAILED_BEFORE_PERSISTENCE"
        next_action="R46_R14_R4_R3_R3_R6_R6_R9_TRACE_EXPECTED_VS_ACTUAL_START_VISIT_VALUES"
elif wave3:
    classification="WAVE3_CONTINUATION_EXISTS_DESPITE_VISIT_INVARIANT_FAILURE_DO_NOT_RERUN_SEARCH"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_AUDIT_EXISTING_WAVE3_CONTINUATION_ONLY"
elif not search_definitely_executed_before_failure:
    classification="VISIT_INVARIANT_FAILURE_NOT_PROVEN_POST_SEARCH"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_TRACE_CONTROL_FLOW_TO_FAIL_SITE"
else:
    classification="POST_SEARCH_VISIT_FAILURE_REQUIRES_MORE_EVIDENCE"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_TRACE_VISIT_AUTHORITY_AND_PARTIAL_SIDE_EFFECTS"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r8-post-search-visit-invariant-audit-v1",
    "audit_mode":"READ_ONLY_POST_SEARCH_VISIT_INVARIANT_AND_PARTIAL_ARTIFACT_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "failed_command_sha_exact":True,
        "failed_guard_rc_1":True,
        "rerun_forbidden":True,
        "exact_fail_reason_confirmed":True,
        "search_execute_assignment_found":
            len(wrapper_flow["result_assignments"])==1,
        "visit_invariant_fail_site_found":
            len(wrapper_flow["fail_details"])==1,
        "search_line_before_fail_line":execute_line<fail_line,
        "fail_condition_references_result":condition_uses_result,
        "search_definitely_executed_before_failure":
            search_definitely_executed_before_failure,
        "failure_before_persistence":failure_before_persistence,
        "core_input_root_visit_counts_uses_committed":core_uses_committed,
        "visit_invariant_uses_committed":condition_uses_committed,
        "wave3_continuation_absent":not wave3,
        "partial_real_artifact_absent":not partial_real,
        "source_snapshots_unchanged_all_10":
            all(source_unchanged.values()),
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "control_flow":{
        "execute_line":execute_line,
        "fail_line":fail_line,
        "fail_condition":fail_condition_text,
        "fail_condition_names":sorted(condition_names),
        "first_writer_after_fail_line":first_writer_after_fail,
        "wrapper_flow":wrapper_flow,
        "exact_reason_sites":reason_sites,
    },
    "prestate_root_visits":pre_visits,
    "command_bound_json_artifacts":json_args,
    "visit_evidence":visit_evidence,
    "root_visit_comparison":root_visit_comparison,
    "execution_window":{
        "visited_file_count":visited,
        "window_file_count":len(window_files),
        "partial_real_artifact_count":len(partial_real),
        "files":window_files[:1200],
        "partial_real_artifacts":partial_real[:500],
    },
    "wave3_continuation_candidates":wave3,
    "source_snapshots_unchanged":source_unchanged,
    "source_modified":False,
    "formal_runner_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":search_definitely_executed_before_failure,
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

cf=d["control_flow"]
print("EXECUTE_LINE="+str(cf["execute_line"]))
print("FAIL_LINE="+str(cf["fail_line"]))
print("FIRST_WRITER_AFTER_FAIL_LINE="+str(cf["first_writer_after_fail_line"]))
print("FAIL_CONDITION="+cf["fail_condition"].replace("\n"," ")[:12000])
print("FAIL_CONDITION_NAMES="+json.dumps(cf["fail_condition_names"]))
print("PARTIAL_REAL_ARTIFACT_COUNT="+str(d["execution_window"]["partial_real_artifact_count"]))
print("WAVE3_CONTINUATION_CANDIDATE_COUNT="+str(len(d["wave3_continuation_candidates"])))

for root,row in sorted(d["root_visit_comparison"].items()):
    print(
        "ROOT_VISIT_AUTHORITY "
        f"root_id={root} latest_snapshot_start={row['latest_snapshot_start_visits']} "
        f"candidate_values={json.dumps(row['candidate_distinct_visit_values'])} "
        f"lower={json.dumps(row['lower_than_latest'])} "
        f"equal={json.dumps(row['equal_to_latest'])} "
        f"higher={json.dumps(row['higher_than_latest'])}"
    )
    for ev in row["evidence"][:20]:
        print(
            "ROOT_VISIT_EVIDENCE "
            f"root_id={root} field={ev['field']} value={ev['value']} "
            f"option={ev['source_option']} location={ev['location']} "
            f"path={ev['source_path']}"
        )

for row in cf["wrapper_flow"]["result_assignments"]:
    print(
        "SEARCH_ASSIGNMENT "
        f"line={row['line']} text={row['text'].replace(chr(10),' ')[:7000]}"
    )
for row in cf["wrapper_flow"]["fail_details"]:
    cond=row.get("condition") or {}
    print(
        "VISIT_FAIL_SITE "
        f"line={row['line']} condition_line={cond.get('line')} "
        f"condition={str(cond.get('test')).replace(chr(10),' ')[:10000]}"
    )
for row in cf["wrapper_flow"]["core_input_root_visit_count_assignments"]:
    print(
        "CORE_INPUT_VISITS "
        f"line={row['line']} text={row['text'].replace(chr(10),' ')[:10000]}"
    )
for row in d["execution_window"]["partial_real_artifacts"][:50]:
    print(
        "PARTIAL_ARTIFACT "
        f"role={row['role']} size={row['size']} "
        f"input_wave={row.get('input_wave_index')} wave={row.get('wave_index')} "
        f"root_count={row.get('root_count')} sims={row.get('simulations_per_root')} "
        f"path={row['path']} sha={row.get('sha256')}"
    )
for row in d["wave3_continuation_candidates"][:20]:
    print(
        "WAVE3_CONTINUATION "
        f"path={row['path']} sha={row['sha256']} "
        f"total={row['total_simulation_count']}"
    )
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R8_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_POST_SEARCH_VISIT_INVARIANT_AND_PARTIAL_ARTIFACT_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "FAILED_FINGERPRINT_ALREADY_CLAIMED=true"
  echo "FAILED_FINGERPRINT_RERUN_PERMITTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |EXECUTE_LINE|FAIL_LINE|FIRST_WRITER_AFTER_FAIL_LINE|FAIL_CONDITION|FAIL_CONDITION_NAMES|PARTIAL_REAL_ARTIFACT_COUNT|WAVE3_CONTINUATION_CANDIDATE_COUNT|ROOT_VISIT_AUTHORITY |ROOT_VISIT_EVIDENCE |SEARCH_ASSIGNMENT |VISIT_FAIL_SITE |CORE_INPUT_VISITS |PARTIAL_ARTIFACT |WAVE3_CONTINUATION )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
