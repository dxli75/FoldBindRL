#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_search_saturation_review_contract_${STAMP}"
REPORT="$OUT/r46_r14_r4_search_saturation_review.json"
DETAILS="$OUT/r46_r14_r4_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_EXEC="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R2_execute_same_tree_continuation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_EXEC:-}" ] && [ -d "$LATEST_EXEC" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"

PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
PRE="$LATEST_EXEC/preflight.json"
POST="$LATEST_EXEC/post_execution_audit.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$PERSIST_REPORT" "$PRE" "$POST" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PERSIST_REPORT" "$PRE" "$POST" "$RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[2]).resolve()
PRE=pathlib.Path(sys.argv[3]).resolve()
POST=pathlib.Path(sys.argv[4]).resolve()
RUNNER=pathlib.Path(sys.argv[5]).resolve()

SEARCH_STAGE="SEARCH_SATURATION_REVIEW"
NO_FRESH="NO_FRESH_TERMINAL_EVENTS"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for value in x.values():
            yield from walk(value)
    elif isinstance(x,list):
        for value in x:
            yield from walk(value)

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def parent_map(tree):
    parents={}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            parents[child]=parent
    return parents

def enclosing_function(node,parents):
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enclosing_conditions(node,parents,source):
    rows=[]
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,ast.If):
            rows.append({
                "line":cur.lineno,
                "test":src(source,cur.test),
            })
    return rows

def numeric_fields(document):
    rows=[]
    interest=re.compile(
        r"(visit|node|depth|expand|frontier|child|terminal|candidate|"
        r"stagn|satur|entropy|budget|simulation|unexpanded|legal)",
        re.I,
    )
    def rec(value,path):
        if isinstance(value,dict):
            for key,child in value.items():
                p=f"{path}.{key}" if path else str(key)
                if (
                    isinstance(child,(int,float))
                    and not isinstance(child,bool)
                    and interest.search(str(key))
                ):
                    rows.append({
                        "path":p,
                        "key":str(key),
                        "value":child,
                    })
                rec(child,p)
        elif isinstance(value,list):
            for idx,child in enumerate(value):
                rec(child,f"{path}[{idx}]")
    rec(document,"")
    return rows

persist=obj(PERSIST_REPORT)
pre=obj(PRE)
post=obj(POST)

if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("R14_R3_R3_R1 persistent state is not complete")
if persist.get("classification")!="ALL_10_ROOT_POST_SEARCH_STATES_PERSISTED":
    raise RuntimeError(
        "R14_R3_R3_R1 persistence classification differs: "
        +str(persist.get("classification"))
    )

core=post.get("checks") or {}
required_core=(
    "runner_rc_zero",
    "total_simulations_320",
    "root_count_10",
    "every_root_visit_delta_32",
    "preserved_terminal_events_7",
    "preserved_native_backups_7",
    "candidate_ledger_reset_false",
    "same_run_q_visit_reuse_verified",
    "fresh_candidate_exclusion_verified",
    "model_checkpoint_unchanged",
    "gpu_binding_verified",
)
for key in required_core:
    if core.get(key) is not True:
        raise RuntimeError(f"real search core check is not true: {key}")

details=post.get("details") or {}
result_path_value=details.get("continuation_result_path")
if not isinstance(result_path_value,str):
    raise RuntimeError("continuation result path is absent")
result_path=pathlib.Path(result_path_value).resolve()
result=obj(result_path)
if sha(result_path)!=result_path.stem:
    raise RuntimeError("continuation result is not content-addressed")

fresh=int(details.get("fresh_terminal_request_count",-1))
ledger_before=int(details.get("candidate_ledger_issued_count_before",-1))
ledger_after=int(details.get("candidate_ledger_issued_count_after",-1))

real_outcome_checks={
    "fresh_terminal_requests_zero":fresh==0,
    "ledger_unchanged_7_to_7":ledger_before==7 and ledger_after==7,
    "terminal_yield_status_exact":
        result.get("terminal_yield_status")==NO_FRESH,
    "next_stage_exact":
        result.get("next_stage")==SEARCH_STAGE,
    "persistent_state_complete":
        persist.get("persistent_state_complete") is True,
}
if not all(real_outcome_checks.values()):
    raise RuntimeError(
        "real saturation-review route outcome differs: "
        +json.dumps(real_outcome_checks,sort_keys=True)
    )

# ------------------------------------------------------------------
# Source-wide exact literal trace.
# ------------------------------------------------------------------
py_paths=[]
for root in (P/"src"/"foldbindrl",P/"scripts"):
    if not root.exists():
        continue
    py_paths.extend(path.resolve() for path in root.rglob("*.py"))

literal_hits=[]
parse_errors=[]
source_records={}

for path in sorted(set(py_paths)):
    try:
        if path.stat().st_size>5_000_000:
            continue
        source=path.read_text(encoding="utf-8",errors="ignore")
        tree=ast.parse(source)
    except Exception as exc:
        parse_errors.append({"path":str(path),"error":str(exc)})
        continue

    if (
        SEARCH_STAGE not in source
        and NO_FRESH not in source
        and "saturat" not in source.lower()
        and "stagn" not in source.lower()
    ):
        continue

    source_records[str(path)]={"source":source,"tree":tree}
    parents=parent_map(tree)

    for node in ast.walk(tree):
        if not (
            isinstance(node,ast.Constant)
            and isinstance(node.value,str)
            and node.value in {SEARCH_STAGE,NO_FRESH}
        ):
            continue
        fn=enclosing_function(node,parents)
        literal_hits.append({
            "path":str(path),
            "line":node.lineno,
            "literal":node.value,
            "function":None if fn is None else fn.name,
            "conditions":enclosing_conditions(node,parents,source),
            "statement":src(
                source,
                parents.get(node,node),
            )[:4000],
        })

# ------------------------------------------------------------------
# Search for actual review/decision implementations and frozen thresholds.
# ------------------------------------------------------------------
review_terms=re.compile(
    r"(search[_ -]?satur|saturation|stagnation|no[_ -]?fresh|"
    r"zero[_ -]?terminal|patience|continue[_ -]?search|stop[_ -]?search|"
    r"next[_ -]?wave)",
    re.I,
)
threshold_terms=re.compile(
    r"(threshold|min_|max_|patience|window|consecutive|stagn|satur|"
    r"budget|wave_limit|max_wave|min_fresh|terminal_yield)",
    re.I,
)
decision_terms=re.compile(
    r"(CONTINUE|STOP|SATURATED|EXHAUSTED|RETRY|NEXT_WAVE|"
    r"SEARCH_SATURATION_REVIEW|TERMINAL_EVALUATION)",
    re.I,
)

function_candidates=[]
threshold_evidence=[]
decision_literals=[]
module_candidates=set()

for path_str,record in source_records.items():
    path=pathlib.Path(path_str)
    source=record["source"]
    tree=record["tree"]

    for node in ast.walk(tree):
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            fn_source=src(source,node)
            if review_terms.search(node.name) or review_terms.search(fn_source):
                function_candidates.append({
                    "path":path_str,
                    "function":node.name,
                    "line":node.lineno,
                    "source":fn_source[:16000],
                })
                module_candidates.add(path_str)

        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            text=src(source,node)
            if threshold_terms.search(text):
                threshold_evidence.append({
                    "path":path_str,
                    "line":node.lineno,
                    "source":text[:4000],
                })

        if (
            isinstance(node,ast.Constant)
            and isinstance(node.value,str)
            and decision_terms.fullmatch(node.value)
        ):
            decision_literals.append({
                "path":path_str,
                "line":node.lineno,
                "value":node.value,
            })

# Additional configs/docs evidence, text-only, for explicit saturation policy.
text_policy_hits=[]
for root in (
    P/"configs",
    P/"docs",
    P/"resources",
):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in {
            ".json",".yaml",".yml",".toml",".md",".txt"
        }:
            continue
        try:
            if path.stat().st_size>5_000_000:
                continue
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if not review_terms.search(text):
            continue
        lines=text.splitlines()
        hit_lines=[
            idx for idx,line in enumerate(lines,1)
            if review_terms.search(line)
        ]
        excerpts=[]
        for line_no in hit_lines[:20]:
            lo=max(1,line_no-2)
            hi=min(len(lines),line_no+3)
            excerpts.append(
                "\n".join(
                    f"{n}:{lines[n-1]}"
                    for n in range(lo,hi+1)
                )
            )
        text_policy_hits.append({
            "path":str(path.resolve()),
            "hit_lines":hit_lines[:50],
            "excerpts":excerpts[:20],
        })

# Locate the exact routing assignment in the current runner.
runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)
runner_parents=parent_map(runner_tree)

route_rows=[]
for node in ast.walk(runner_tree):
    text=src(runner_source,node)
    if not text:
        continue
    if SEARCH_STAGE in text or NO_FRESH in text:
        if isinstance(node,(ast.Assign,ast.AnnAssign,ast.If,ast.IfExp)):
            route_rows.append({
                "line":node.lineno,
                "node_type":type(node).__name__,
                "source":text[:8000],
            })

# Deduplicate route rows by line/type/source.
dedup={}
for row in route_rows:
    key=(row["line"],row["node_type"],row["source"])
    dedup[key]=row
route_rows=list(dedup.values())
route_rows.sort(key=lambda row:(row["line"],row["node_type"]))

# Inspect continuation result and persisted snapshots for available review
# evidence. This does not invent a decision criterion.
result_numeric=numeric_fields(result)

snapshot_numeric={}
latest_by_root=persist.get("latest_snapshot_by_root") or {}
for root,row in latest_by_root.items():
    if not isinstance(row,dict):
        continue
    path_value=row.get("path")
    if not isinstance(path_value,str):
        continue
    path=pathlib.Path(path_value)
    if not path.exists():
        continue
    try:
        document=obj(path)
    except Exception:
        continue
    snapshot_numeric[root]=numeric_fields(document)

# Decide whether a real automated saturation-decision contract exists.
# A mere route label is not enough: require a function/module that combines
# saturation/stagnation semantics with an explicit CONTINUE/STOP-like decision
# or threshold evidence.
review_decision_functions=[]
for row in function_candidates:
    source=row["source"]
    has_review=review_terms.search(source) is not None
    has_decision=decision_terms.search(source) is not None
    has_threshold=threshold_terms.search(source) is not None
    if has_review and (has_decision or has_threshold):
        review_decision_functions.append({
            **row,
            "has_decision_literal":has_decision,
            "has_threshold_semantics":has_threshold,
        })

# Filter out the continuation runner's routing-only main() unless it actually
# contains additional review threshold/stop logic beyond the two route labels.
substantive_review_functions=[]
for row in review_decision_functions:
    source=row["source"]
    literal_count=source.count(SEARCH_STAGE)+source.count(NO_FRESH)
    threshold_specific=any(
        term in source.lower()
        for term in (
            "patience","stagnation","saturation_threshold",
            "max_no_fresh","consecutive_no_fresh","min_fresh",
            "stop_search","continue_search","max_wave",
        )
    )
    explicit_continue_stop=bool(
        re.search(
            r'["\'](?:CONTINUE[^"\']*|STOP[^"\']*|SATURATED|EXHAUSTED)["\']',
            source,
            re.I,
        )
    )
    if threshold_specific or explicit_continue_stop:
        substantive_review_functions.append(row)

automated_contract_found=bool(substantive_review_functions)

if automated_contract_found:
    classification="PRODUCTION_SEARCH_SATURATION_DECISION_CONTRACT_FOUND"
    next_action=(
        "R46_R14_R4_R1_INVOKE_OR_AUDIT_PRODUCTION_SATURATION_DECISION_"
        "ON_REAL_PERSISTED_WAVE_STATE"
    )
elif (
    literal_hits
    and any(row["literal"]==SEARCH_STAGE for row in literal_hits)
    and any(row["literal"]==NO_FRESH for row in literal_hits)
):
    classification=(
        "SEARCH_SATURATION_REVIEW_ROUTE_PROVEN_"
        "NO_FROZEN_AUTOMATED_STOP_CONTINUE_CONTRACT_FOUND"
    )
    next_action=(
        "R46_R14_R4_R1_AUDIT_EXISTING_BUDGET_OR_WAVE_LIMIT_AUTHORITIES_"
        "BEFORE_DECIDING_CONTINUE_OR_STOP"
    )
else:
    classification="SEARCH_SATURATION_REVIEW_CONTRACT_NOT_RESOLVED"
    next_action="R46_R14_R4_R1_READ_ONLY_TRACE_NEXT_STAGE_GENERATOR"

report={
    "contract":"r46-r14-r4-search-saturation-review-contract-audit-v1",
    "audit_mode":"READ_ONLY_SOURCE_CONTRACT_AND_REAL_WAVE_EVIDENCE_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "real_outcome_checks":real_outcome_checks,
    "continuation_result_path":str(result_path),
    "continuation_result_sha256":result_path.stem,
    "fresh_terminal_request_count":fresh,
    "candidate_ledger_issued_count_before":ledger_before,
    "candidate_ledger_issued_count_after":ledger_after,
    "terminal_yield_status":result.get("terminal_yield_status"),
    "result_next_stage":result.get("next_stage"),
    "source_literal_hits":literal_hits,
    "source_literal_hit_count":len(literal_hits),
    "runner_route_rows":route_rows,
    "function_candidates":function_candidates,
    "review_decision_functions":review_decision_functions,
    "substantive_review_functions":substantive_review_functions,
    "automated_saturation_contract_found":automated_contract_found,
    "threshold_evidence":threshold_evidence,
    "decision_literals":decision_literals,
    "text_policy_hits":text_policy_hits,
    "parse_errors":parse_errors,
    "result_numeric_review_evidence":result_numeric[:300],
    "snapshot_numeric_review_evidence":{
        root:rows[:200]
        for root,rows in snapshot_numeric.items()
    },
    "persistent_state_complete":
        persist.get("persistent_state_complete") is True,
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

print("SATURATION_CLASSIFICATION="+d["classification"])
print(
    "AUTOMATED_SATURATION_CONTRACT_FOUND="
    +str(bool(d["automated_saturation_contract_found"])).lower()
)
print("NEXT_ACTION="+d["next_action"])
print("CONTINUATION_RESULT_SHA256="+d["continuation_result_sha256"])
print(
    "FRESH_TERMINAL_REQUEST_COUNT="
    +str(d["fresh_terminal_request_count"])
)
print(
    "CANDIDATE_LEDGER_ISSUED_COUNT_BEFORE="
    +str(d["candidate_ledger_issued_count_before"])
)
print(
    "CANDIDATE_LEDGER_ISSUED_COUNT_AFTER="
    +str(d["candidate_ledger_issued_count_after"])
)
print("TERMINAL_YIELD_STATUS="+str(d["terminal_yield_status"]))
print("RESULT_NEXT_STAGE="+str(d["result_next_stage"]))
print(
    "SOURCE_LITERAL_HIT_COUNT="
    +str(d["source_literal_hit_count"])
)
print(
    "SUBSTANTIVE_REVIEW_FUNCTION_COUNT="
    +str(len(d["substantive_review_functions"]))
)
print(
    "TEXT_POLICY_HIT_COUNT="
    +str(len(d["text_policy_hits"]))
)

for key,value in sorted(d["real_outcome_checks"].items()):
    print("REAL_OUTCOME_CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["runner_route_rows"][:12]:
    print(
        "RUNNER_ROUTE "
        f"line={row['line']} type={row['node_type']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["substantive_review_functions"][:12]:
    print(
        "SATURATION_FUNCTION "
        f"path={row['path']} function={row['function']} line={row['line']} "
        f"has_decision={str(bool(row['has_decision_literal'])).lower()} "
        f"has_threshold={str(bool(row['has_threshold_semantics'])).lower()}"
    )

for row in d["text_policy_hits"][:8]:
    print(
        "POLICY_HIT "
        f"path={row['path']} "
        f"lines={','.join(str(x) for x in row['hit_lines'][:10])}"
    )
PY

CLASSIFICATION="$(
  grep '^SATURATION_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
AUTO="$(
  grep '^AUTOMATED_SATURATION_CONTRACT_FOUND=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_SOURCE_CONTRACT_AND_REAL_WAVE_EVIDENCE_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "R46_R14_PERSISTENT_SAME_TREE_STATE_READY=true"

  grep -E \
'^(SATURATION_CLASSIFICATION|AUTOMATED_SATURATION_CONTRACT_FOUND|NEXT_ACTION|CONTINUATION_RESULT_SHA256|FRESH_TERMINAL_REQUEST_COUNT|CANDIDATE_LEDGER_ISSUED_COUNT_BEFORE|CANDIDATE_LEDGER_ISSUED_COUNT_AFTER|TERMINAL_YIELD_STATUS|RESULT_NEXT_STAGE|SOURCE_LITERAL_HIT_COUNT|SUBSTANTIVE_REVIEW_FUNCTION_COUNT|TEXT_POLICY_HIT_COUNT|REAL_OUTCOME_CHECK|RUNNER_ROUTE|SATURATION_FUNCTION|POLICY_HIT)' \
    "$DETAILS" || true

  if [ "$AUTO" = "true" ]; then
    echo "R46_R14_SEARCH_SATURATION_REVIEW_CONTRACT_READY=true"
    echo "NEXT=R46_R14_R4_R1_INVOKE_OR_AUDIT_PRODUCTION_SATURATION_DECISION_ON_REAL_PERSISTED_WAVE_STATE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_STATUS=PASS"
  elif [ "$CLASSIFICATION" = "SEARCH_SATURATION_REVIEW_ROUTE_PROVEN_NO_FROZEN_AUTOMATED_STOP_CONTINUE_CONTRACT_FOUND" ]; then
    echo "R46_R14_SEARCH_SATURATION_REVIEW_ROUTE_READY=true"
    echo "R46_R14_AUTOMATED_STOP_CONTINUE_CRITERIA_READY=false"
    echo "NEXT=R46_R14_R4_R1_AUDIT_EXISTING_BUDGET_OR_WAVE_LIMIT_AUTHORITIES_BEFORE_DECIDING_CONTINUE_OR_STOP"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_STATUS=PASS_ROUTE_ONLY"
  else
    echo "R46_R14_SEARCH_SATURATION_REVIEW_CONTRACT_READY=false"
    echo "NEXT=R46_R14_R4_R1_READ_ONLY_TRACE_NEXT_STAGE_GENERATOR"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_STATUS=FAIL_NO_SEARCH_REEXECUTION"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$AUTO" = "true" ] || \
[ "$CLASSIFICATION" = "SEARCH_SATURATION_REVIEW_ROUTE_PROVEN_NO_FROZEN_AUTOMATED_STOP_CONTINUE_CONTRACT_FOUND" ]
