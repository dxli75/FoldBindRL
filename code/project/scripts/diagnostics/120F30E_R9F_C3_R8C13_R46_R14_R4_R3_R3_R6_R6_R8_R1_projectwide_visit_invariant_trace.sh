#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R8_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_projectwide_visit_invariant_trace_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r8_r1_visit_invariant.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r6_r8_r1_details.txt"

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

[ -n "${RUN_DIR:-}" ] && [ -d "$RUN_DIR" ] \
  || fail 2 "R6_R6_R7_RUN_DIR_NOT_FOUND"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R6_R6_R6_FREEZE_DIR_NOT_FOUND"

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
    rows=[]
    for lineno,line in enumerate(joined.splitlines(),1):
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        rows.append({
            "logical_line":lineno,
            "raw":stripped,
            "tokens":shlex.split(stripped,comments=True,posix=True),
        })
    return raw,rows

def parse_options(tokens:list[str],start:int):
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

def find_reason_sites():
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
        compile(tree,str(path),"exec")
        parent={}
        for p in ast.walk(tree):
            for child in ast.iter_child_nodes(p):
                parent[child]=p

        def seg(node):
            try:
                return ast.get_source_segment(source,node) or ast.unparse(node)
            except Exception:
                return ""

        def owner_fn(node):
            cur=node
            while cur in parent:
                cur=parent[cur]
                if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    return cur
            return None

        lines=source.splitlines()
        matched_constant=False
        for node in ast.walk(tree):
            if not (
                isinstance(node,ast.Constant)
                and isinstance(node.value,str)
                and node.value==FAIL_REASON
            ):
                continue
            matched_constant=True
            fn=owner_fn(node)

            stmt=node
            while stmt in parent and not isinstance(
                parent[stmt],
                (ast.Raise,ast.Return,ast.Expr,ast.Assign,ast.AnnAssign,ast.Call),
            ):
                stmt=parent[stmt]
            if stmt in parent:
                stmt=parent[stmt]

            cur=node
            conditions=[]
            while cur in parent:
                cur=parent[cur]
                if isinstance(cur,ast.If):
                    conditions.append({
                        "line":cur.lineno,
                        "test":seg(cur.test),
                    })
                if fn is not None and cur is fn:
                    break

            line=getattr(stmt,"lineno",node.lineno)
            end=getattr(stmt,"end_lineno",node.lineno)
            rows.append({
                "path":str(path),
                "sha256":sha(path),
                "line":line,
                "function":None if fn is None else fn.name,
                "statement_kind":type(stmt).__name__,
                "statement":seg(stmt),
                "conditions":conditions,
                "excerpt":"\n".join(
                    f"{i}:{lines[i-1]}"
                    for i in range(
                        max(1,line-18),
                        min(len(lines),end+24)+1,
                    )
                ),
            })

        if not matched_constant:
            # String may be part of a larger literal/f-string. Preserve the
            # textual source site without aborting the audit.
            for idx,line in enumerate(lines,1):
                if FAIL_REASON in line:
                    rows.append({
                        "path":str(path),
                        "sha256":sha(path),
                        "line":idx,
                        "function":None,
                        "statement_kind":"TEXT",
                        "statement":line.strip(),
                        "conditions":[],
                        "excerpt":"\n".join(
                            f"{i}:{lines[i-1]}"
                            for i in range(max(1,idx-18),min(len(lines),idx+24)+1)
                        ),
                    })
    rows.sort(key=lambda r:(r["path"],r["line"],r["statement_kind"]))
    return rows

def analyze_wrapper(path:pathlib.Path, reason_symbols:set[str]):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")
    parent={}
    for p in ast.walk(tree):
        for child in ast.iter_child_nodes(p):
            parent[child]=p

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
        raise RuntimeError("wrapper main() missing")

    execute_calls=[]
    writer_calls=[]
    relevant_rows=[]
    calls_after_execute=[]

    for node in ast.walk(main):
        if isinstance(node,ast.Call):
            text=seg(node)
            try:
                fn=ast.unparse(node.func)
            except Exception:
                fn=""
            tail=fn.split(".")[-1]
            if tail=="execute_resumable_search_wave":
                execute_calls.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "call":text,
                })
            if tail in ("write_interleaved_wave_artifacts","_write"):
                writer_calls.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "function":tail,
                    "call":text,
                })
            if tail in reason_symbols:
                calls_after_execute.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "function":tail,
                    "call":text,
                })

        text=""
        kind=None
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            text=seg(node); kind="ASSIGN"
        elif isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,ast.Raise):
            text=seg(node); kind="RAISE"
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"

        if text and any(token in text for token in (
            "root_visit_count_before",
            "root_visit_count_after",
            "root_visits",
            "input_root_visit_counts",
            "output_root_visit_counts",
            "committed",
            "post-backup visits",
            "wave did not start",
        )):
            relevant_rows.append({
                "line":node.lineno,
                "end_line":getattr(node,"end_lineno",node.lineno),
                "kind":kind,
                "text":text[:16000],
            })

    execute_calls.sort(key=lambda r:r["line"])
    writer_calls.sort(key=lambda r:r["line"])
    calls_after_execute.sort(key=lambda r:r["line"])
    relevant_rows.sort(key=lambda r:(r["line"],r["kind"],r["text"]))

    return {
        "path":str(path),
        "sha256":sha(path),
        "execute_calls":execute_calls,
        "writer_calls":writer_calls,
        "reason_symbol_calls":calls_after_execute,
        "relevant_rows":relevant_rows,
    }

def find_reason_symbol_refs(symbols:set[str]):
    rows=[]
    if not symbols:
        return rows
    for path in iter_python_sources():
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(source)
        except Exception:
            continue
        for node in ast.walk(tree):
            if not isinstance(node,ast.Call):
                continue
            try:
                fn=ast.unparse(node.func)
            except Exception:
                continue
            tail=fn.split(".")[-1]
            if tail not in symbols:
                continue
            rows.append({
                "path":str(path),
                "line":node.lineno,
                "function":tail,
                "call":(
                    ast.get_source_segment(source,node)
                    or ast.unparse(node)
                )[:12000],
            })
    rows.sort(key=lambda r:(r["path"],r["line"],r["function"]))
    return rows

def extract_root_visit_evidence(document:Any, root_ids:set[str], source:str):
    rows=[]
    def walk(value:Any, loc:str):
        if isinstance(value,dict):
            root=None
            for key in ("root_id","root_sha256","root"):
                candidate=value.get(key)
                if candidate is not None and str(candidate) in root_ids:
                    root=str(candidate)
                    break
            if root is not None:
                visits={}
                for key,val in value.items():
                    key_l=str(key).lower()
                    if "visit" in key_l and isinstance(val,(int,float,str)):
                        try:
                            visits[str(key)]=int(val)
                        except Exception:
                            pass
                if visits:
                    rows.append({
                        "root_id":root,
                        "location":loc,
                        "source":source,
                        "visit_fields":visits,
                    })
            for key,child in value.items():
                if isinstance(child,(dict,list)):
                    walk(child,f"{loc}.{key}" if loc else str(key))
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

fail_rows=[]
for idx,line in enumerate(RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines(),1):
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fail_rows.append({"line":idx,"value":value})
if len(fail_rows)!=1 or fail_rows[0]["value"].get("reason")!=FAIL_REASON:
    raise RuntimeError("exact wrapper FAIL JSON differs")

raw,statement_rows=parse_shell(COMMAND)
exec_rows=[r for r in statement_rows if r["tokens"] and r["tokens"][0]=="exec"]
if len(exec_rows)!=1:
    raise RuntimeError("exec statement count differs")
options=parse_options(exec_rows[0]["tokens"],3)

reason_sites=find_reason_sites()
reason_symbols={
    row["function"] for row in reason_sites
    if isinstance(row.get("function"),str)
}
wrapper_analysis=analyze_wrapper(WRAPPER,reason_symbols)
formal_analysis=analyze_wrapper(FORMAL_RUNNER,reason_symbols)
symbol_refs=find_reason_symbol_refs(reason_symbols)

execute_calls=wrapper_analysis["execute_calls"]
if len(execute_calls)!=1:
    raise RuntimeError(
        f"wrapper execute_resumable_search_wave call count={len(execute_calls)}"
    )
execute_line=execute_calls[0]["line"]

# Direct reason site in wrapper, if present.
wrapper_reason_sites=[
    row for row in reason_sites
    if pathlib.Path(row["path"]).resolve()==WRAPPER
]
direct_post_search_sites=[
    row for row in wrapper_reason_sites
    if row["line"]>execute_line
]

# Calls from wrapper main to a helper that owns the reason string.
helper_post_search_calls=[
    row for row in wrapper_analysis["reason_symbol_calls"]
    if row["line"]>execute_line
]

# If neither direct nor direct helper call exists, use project-wide call refs
# and source-relative evidence; do not crash.
post_search_failure_proven=bool(
    direct_post_search_sites or helper_post_search_calls
)

# A stronger source-line heuristic: any wrapper relevant condition/raise after
# execute containing the exact semantic tokens can establish post-search order
# even if the exact string is produced by an imported exception helper.
semantic_post_search_rows=[
    row for row in wrapper_analysis["relevant_rows"]
    if row["line"]>execute_line
    and (
        "root_visit_count_before" in row["text"]
        or "post-backup visits" in row["text"]
        or "wave did not start" in row["text"]
    )
]
if semantic_post_search_rows:
    post_search_failure_proven=True

writer_lines=sorted({
    row["line"] for row in wrapper_analysis["writer_calls"]
    if isinstance(row.get("line"),int)
})
first_writer_after_execute=next(
    (line for line in writer_lines if line>execute_line),
    None,
)

failure_lines=[
    row["line"] for row in direct_post_search_sites
] + [
    row["line"] for row in helper_post_search_calls
] + [
    row["line"] for row in semantic_post_search_rows
]
first_failure_line=min(failure_lines) if failure_lines else None

failure_before_persistence=(
    first_failure_line is not None
    and first_writer_after_execute is not None
    and first_failure_line < first_writer_after_execute
)

# Visit-authority evidence from all command-bound JSON arguments.
root_ids=set(pre["roots"])
pre_visits={root:int(row["visits"]) for root,row in pre["roots"].items()}
json_args=[]
visit_evidence=[]
for key,value in options.items():
    if not isinstance(value,str) or not value.startswith("/"):
        continue
    path=pathlib.Path(value).resolve()
    if not path.is_file() or path.suffix.lower()!=".json":
        continue
    record={
        "option":key,
        "path":str(path),
        "sha256":sha(path),
    }
    json_args.append(record)
    try:
        doc=obj(path)
    except Exception:
        continue
    for row in extract_root_visit_evidence(doc,root_ids,str(path)):
        visit_evidence.append({
            "source_option":key,
            **row,
        })

by_root=defaultdict(list)
for row in visit_evidence:
    for field,value in row["visit_fields"].items():
        by_root[row["root_id"]].append({
            "field":field,
            "value":int(value),
            "source_option":row["source_option"],
            "source_path":row["source"],
            "location":row["location"],
        })

root_visit_comparison={}
for root in sorted(root_ids):
    current=pre_visits[root]
    evidence=by_root.get(root,[])
    distinct=sorted(set(x["value"] for x in evidence))
    root_visit_comparison[root]={
        "latest_snapshot_start_visits":current,
        "candidate_distinct_visit_values":distinct,
        "lower_than_latest":[x for x in distinct if x<current],
        "equal_to_latest":[x for x in distinct if x==current],
        "higher_than_latest":[x for x in distinct if x>current],
        "evidence":evidence,
    }

# Source evidence for committed-vs-result comparison and continuation input
# visits. This is intentionally semantic rather than tied to one exact AST form.
wrapper_relevant_blob="\n".join(
    row["text"] for row in wrapper_analysis["relevant_rows"]
)
committed_visit_contract_present=(
    "committed" in wrapper_relevant_blob
    and (
        "root_visits" in wrapper_relevant_blob
        or "input_root_visit_counts" in wrapper_relevant_blob
    )
)
result_before_visit_contract_present=(
    "root_visit_count_before" in wrapper_relevant_blob
)
input_counts_from_committed_present=(
    "input_root_visit_counts" in wrapper_relevant_blob
    and "committed" in wrapper_relevant_blob
)

# Search execution window for partial persistence.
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

window_files.sort(key=lambda r:(r["mtime_ns"],r["path"]))
excluded={
    "RUN_LOG","PRESTATE","GUARD_STARTED","GUARD_FINISHED",
    "CANARY_DIAGNOSTIC","EXECUTION_GUARD",
}
partial_real=[row for row in window_files if row["role"] not in excluded]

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

source_unchanged={}
for root,row in pre["roots"].items():
    path=pathlib.Path(row["path"]).resolve()
    source_unchanged[root]=path.is_file() and sha(path)==row["sha256"]

# Classification is deliberately conservative.
if wave3:
    classification="WAVE3_CONTINUATION_EXISTS_DO_NOT_RERUN_SEARCH"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_AUDIT_EXISTING_WAVE3_CONTINUATION_ONLY"
elif (
    post_search_failure_proven
    and failure_before_persistence
    and committed_visit_contract_present
    and result_before_visit_contract_present
):
    classification="POST_SEARCH_LEGACY_POST_BACKUP_VISIT_AUTHORITY_REJECTED_LATEST_SNAPSHOT_START_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_PATCH_CANARY_VISIT_START_AUTHORITY_TO_RESTORED_SNAPSHOT_AND_FREEZE_NEW_FINGERPRINT"
elif post_search_failure_proven and failure_before_persistence:
    classification="POST_SEARCH_VISIT_INVARIANT_FAILURE_BEFORE_PERSISTENCE_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_TRACE_EXPECTED_VS_RESTORED_START_VISITS"
elif post_search_failure_proven:
    classification="POST_SEARCH_VISIT_INVARIANT_FAILURE_PROVEN_PERSISTENCE_ORDER_UNRESOLVED"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_AUDIT_WRITER_ORDER_AND_SIDE_EFFECTS"
else:
    classification="VISIT_INVARIANT_REASON_FOUND_BUT_POST_SEARCH_CALL_ORDER_NOT_YET_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R6_R9_TRACE_REASON_HELPER_CALL_CHAIN"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r8-r1-projectwide-visit-invariant-trace-v1",
    "audit_mode":"READ_ONLY_PROJECTWIDE_VISIT_INVARIANT_CALL_ORDER_AND_ARTIFACT_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "failed_command_sha_exact":True,
        "failed_guard_rc_1":True,
        "rerun_forbidden":True,
        "exact_fail_reason_confirmed":True,
        "exact_reason_source_found_projectwide":bool(reason_sites),
        "reason_function_symbol_found":bool(reason_symbols),
        "wrapper_execute_call_exactly_one":len(execute_calls)==1,
        "post_search_failure_proven":post_search_failure_proven,
        "failure_before_persistence":failure_before_persistence,
        "committed_visit_contract_present":committed_visit_contract_present,
        "result_root_visit_count_before_contract_present":
            result_before_visit_contract_present,
        "input_root_visit_counts_from_committed_present":
            input_counts_from_committed_present,
        "wave3_continuation_absent":not wave3,
        "partial_real_artifact_absent":not partial_real,
        "source_snapshots_unchanged_all_10":
            all(source_unchanged.values()),
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "control_flow":{
        "execute_line":execute_line,
        "direct_wrapper_reason_sites":direct_post_search_sites,
        "helper_calls_after_execute":helper_post_search_calls,
        "semantic_post_search_rows":semantic_post_search_rows,
        "first_failure_line":first_failure_line,
        "first_writer_after_execute_line":first_writer_after_execute,
        "reason_sites":reason_sites,
        "reason_symbols":sorted(reason_symbols),
        "reason_symbol_references":symbol_refs,
        "wrapper_analysis":wrapper_analysis,
        "formal_runner_analysis":formal_analysis,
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
    "search_executed":post_search_failure_proven,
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
print("FIRST_FAILURE_LINE="+str(cf["first_failure_line"]))
print("FIRST_WRITER_AFTER_EXECUTE_LINE="+str(cf["first_writer_after_execute_line"]))
print("EXACT_REASON_SOURCE_SITE_COUNT="+str(len(cf["reason_sites"])))
print("REASON_SYMBOLS="+json.dumps(cf["reason_symbols"]))
print("REASON_SYMBOL_REFERENCE_COUNT="+str(len(cf["reason_symbol_references"])))
print("DIRECT_WRAPPER_REASON_SITE_COUNT="+str(len(cf["direct_wrapper_reason_sites"])))
print("HELPER_CALL_AFTER_EXECUTE_COUNT="+str(len(cf["helper_calls_after_execute"])))
print("SEMANTIC_POST_SEARCH_ROW_COUNT="+str(len(cf["semantic_post_search_rows"])))
print("PARTIAL_REAL_ARTIFACT_COUNT="+str(d["execution_window"]["partial_real_artifact_count"]))
print("WAVE3_CONTINUATION_CANDIDATE_COUNT="+str(len(d["wave3_continuation_candidates"])))

for row in cf["reason_sites"][:30]:
    print(
        "REASON_SOURCE "
        f"path={row['path']} line={row['line']} "
        f"function={row['function']} kind={row['statement_kind']} "
        f"statement={row['statement'].replace(chr(10),' ')[:7000]}"
    )
    for cond in row["conditions"]:
        print(
            "REASON_CONDITION "
            f"path={row['path']} line={cond['line']} "
            f"test={cond['test'].replace(chr(10),' ')[:7000]}"
        )

for row in cf["helper_calls_after_execute"][:30]:
    print(
        "POST_SEARCH_HELPER_CALL "
        f"line={row['line']} function={row['function']} "
        f"call={row['call'].replace(chr(10),' ')[:8000]}"
    )

for row in cf["semantic_post_search_rows"][:40]:
    print(
        "POST_SEARCH_VISIT_SOURCE "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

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

for row in cf["wrapper_analysis"]["relevant_rows"][:80]:
    print(
        "WRAPPER_VISIT_SOURCE "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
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
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R8_R1_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_PROJECTWIDE_VISIT_INVARIANT_CALL_ORDER_AND_ARTIFACT_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "FAILED_FINGERPRINT_ALREADY_CLAIMED=true"
  echo "FAILED_FINGERPRINT_RERUN_PERMITTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |EXECUTE_LINE|FIRST_FAILURE_LINE|FIRST_WRITER_AFTER_EXECUTE_LINE|EXACT_REASON_SOURCE_SITE_COUNT|REASON_SYMBOLS|REASON_SYMBOL_REFERENCE_COUNT|DIRECT_WRAPPER_REASON_SITE_COUNT|HELPER_CALL_AFTER_EXECUTE_COUNT|SEMANTIC_POST_SEARCH_ROW_COUNT|PARTIAL_REAL_ARTIFACT_COUNT|WAVE3_CONTINUATION_CANDIDATE_COUNT|REASON_SOURCE |REASON_CONDITION |POST_SEARCH_HELPER_CALL |POST_SEARCH_VISIT_SOURCE |ROOT_VISIT_AUTHORITY |ROOT_VISIT_EVIDENCE |WRAPPER_VISIT_SOURCE |PARTIAL_ARTIFACT |WAVE3_CONTINUATION )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
