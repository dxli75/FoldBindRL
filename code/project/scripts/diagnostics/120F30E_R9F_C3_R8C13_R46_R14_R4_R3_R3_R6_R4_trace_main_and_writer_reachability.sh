#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_main_and_writer_reachability_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r4_main_writer_reachability.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r4_details.txt"

COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"
GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$COMMAND_SHA"
WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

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

FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4_R2_R1_build_latest_snapshot_canary_wrapper_*'
)"
CANARY_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R5_execute_small_gpu3_canary_*'
)"
R6R3_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R3_resolve_command_and_write_mode_*'
)"

for pair in \
  "FREEZE:$FREEZE_DIR" \
  "CANARY:$CANARY_DIR" \
  "R6R3:$R6R3_DIR"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_DIR_NOT_FOUND"
done

COMMAND="$FREEZE_DIR/r46_r14_small_gpu3_canary_command.sh"
OUTER_RUN_LOG="$CANARY_DIR/canary_execution.log"
STARTED="$GUARD/started.json"
FINISHED="$GUARD/finished.json"
R6R3_REPORT="$R6R3_DIR/r46_r14_r4_r3_r3_r6_r3_command_write_mode.json"

for f in "$COMMAND" "$STARTED" "$FINISHED" "$R6R3_REPORT" \
         "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done
[ -e "$OUTER_RUN_LOG" ] || fail 2 "RUN_LOG_NOT_FOUND:$OUTER_RUN_LOG"

OBSERVED_COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
[ "$OBSERVED_COMMAND_SHA" = "$COMMAND_SHA" ] \
  || fail 2 "COMMAND_SHA_DIFFERS:$OBSERVED_COMMAND_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$COMMAND" "$STARTED" "$FINISHED" "$R6R3_REPORT" \
  "$WRAPPER" "$FORMAL_RUNNER" "$OUTER_RUN_LOG" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
COMMAND=pathlib.Path(sys.argv[2]).resolve()
STARTED=pathlib.Path(sys.argv[3]).resolve()
FINISHED=pathlib.Path(sys.argv[4]).resolve()
R6R3_REPORT=pathlib.Path(sys.argv[5]).resolve()
WRAPPER=pathlib.Path(sys.argv[6]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[7]).resolve()
OUTER_RUN_LOG=pathlib.Path(sys.argv[8]).resolve()

COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_shell(path:pathlib.Path):
    raw=path.read_text(encoding="utf-8",errors="ignore")
    logical=re.sub(r"\\\s*\n"," ",raw)
    tokens=shlex.split(logical,comments=True,posix=True)
    return raw,tokens

def is_env_assignment(token:str)->bool:
    return bool(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*",token))

def command_layout(tokens:list[str],wrapper:pathlib.Path):
    env=[]
    idx=0
    while idx < len(tokens) and is_env_assignment(tokens[idx]):
        env.append(tokens[idx])
        idx+=1
    executable=tokens[idx] if idx<len(tokens) else None

    wrapper_indexes=[
        i for i,token in enumerate(tokens)
        if pathlib.Path(token).resolve()==wrapper
        if token.startswith("/")
    ]

    # Find Python script argument position: skip common interpreter options.
    script_candidate=None
    if executable is not None:
        j=idx+1
        while j<len(tokens):
            token=tokens[j]
            if token in ("-u","-B","-E","-s","-S","-O","-OO","-I","-q"):
                j+=1
                continue
            if token in ("-W","-X"):
                j+=2
                continue
            script_candidate=(j,token)
            break

    return {
        "environment_assignments":env,
        "executable_index":idx if executable is not None else None,
        "executable":executable,
        "wrapper_indexes":wrapper_indexes,
        "script_candidate":script_candidate,
    }

def source_audit(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    lines=source.splitlines()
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

    def fn_of(node):
        cur=node
        while cur in parent:
            cur=parent[cur]
            if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                return cur
        return None

    main=next(
        (
            node for node in tree.body
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name=="main"
        ),
        None,
    )
    if main is None:
        raise RuntimeError(f"main() missing: {path}")

    # Top-level calls/invocations of main.
    top_main_calls=[]
    for node in tree.body:
        for child in ast.walk(node):
            if not isinstance(child,ast.Call):
                continue
            try:
                fn=ast.unparse(child.func)
            except Exception:
                fn=""
            if fn=="main":
                top_main_calls.append({
                    "line":child.lineno,
                    "statement":seg(node),
                    "direct_top_level_node_type":type(node).__name__,
                })

    name_main_guards=[]
    for node in tree.body:
        if not isinstance(node,ast.If):
            continue
        test=seg(node.test)
        if "__name__" in test and "__main__" in test:
            name_main_guards.append({
                "line":node.lineno,
                "test":test,
                "body":seg(node),
                "contains_main_call":any(
                    isinstance(child,ast.Call)
                    and (
                        (isinstance(child.func,ast.Name) and child.func.id=="main")
                        or (
                            isinstance(child.func,ast.Name)
                            and child.func.id=="SystemExit"
                            and any(
                                isinstance(arg,ast.Call)
                                and isinstance(arg.func,ast.Name)
                                and arg.func.id=="main"
                                for arg in child.args
                            )
                        )
                    )
                    for child in ast.walk(node)
                ),
            })

    # Main control flow.
    execute_assign=None
    wave_assign=None
    continuation_assign=None
    final_pass_print=None
    for node in ast.walk(main):
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            target_names=[]
            for target in targets:
                try:
                    target_names.append(ast.unparse(target))
                except Exception:
                    pass
            value="" if node.value is None else seg(node.value)
            if "result" in target_names and "execute_resumable_search_wave" in value:
                execute_assign=node
            if "wave_artifact" in target_names and "write_interleaved_wave_artifacts" in value:
                wave_assign=node
            if (
                any("path"==name or "digest"==name or "," in name for name in target_names)
                and "_write" in value
                and "interleaved_mcts_continuations" in value
            ):
                continuation_assign=node

        if isinstance(node,ast.Call):
            text=seg(node)
            if "print" in text and '"status": "PASS"' in text:
                final_pass_print=node

    if execute_assign is None:
        raise RuntimeError("execute_resumable_search_wave assignment missing")
    if wave_assign is None:
        raise RuntimeError("wave writer assignment missing")
    if continuation_assign is None:
        raise RuntimeError("continuation writer assignment missing")

    execute_line=execute_assign.lineno
    wave_line=wave_assign.lineno
    continuation_line=continuation_assign.lineno

    # Any return / exit / raise in main between search and persistence.
    exits=[]
    for node in ast.walk(main):
        line=getattr(node,"lineno",None)
        if line is None or not (execute_line < line < continuation_line):
            continue
        role=None
        expr=""
        if isinstance(node,ast.Return):
            role="RETURN"
            expr="" if node.value is None else seg(node.value)
        elif isinstance(node,ast.Raise):
            role="RAISE"
            expr=seg(node)
        elif isinstance(node,ast.Call):
            try:
                fn=ast.unparse(node.func)
            except Exception:
                fn=""
            if fn in ("sys.exit","exit","quit","SystemExit"):
                role="EXIT_CALL"
                expr=seg(node)
        if role is None:
            continue

        # Collect ancestor conditions up to main.
        conditions=[]
        cur=node
        while cur in parent:
            cur=parent[cur]
            if cur is main:
                break
            if isinstance(cur,ast.If):
                conditions.append({
                    "line":cur.lineno,
                    "test":seg(cur.test),
                })
        exits.append({
            "role":role,
            "line":line,
            "expr":expr,
            "conditions":conditions,
        })

    # Argument-dependent conditions between search and writers.
    branch_conditions=[]
    for node in ast.walk(main):
        if not isinstance(node,ast.If):
            continue
        if not (execute_line < node.lineno < continuation_line):
            continue
        test=seg(node.test)
        if "args." in test or "fresh" in test or "ledger" in test or "write" in test:
            branch_conditions.append({
                "line":node.lineno,
                "test":test,
                "body_preview":seg(node)[:8000],
            })

    # parser arguments and relevant semantics.
    parser_args=[]
    for node in ast.walk(main):
        if not isinstance(node,ast.Call):
            continue
        try:
            fn=ast.unparse(node.func)
        except Exception:
            fn=""
        if not fn.endswith("add_argument"):
            continue
        flags=[
            arg.value
            for arg in node.args
            if isinstance(arg,ast.Constant) and isinstance(arg.value,str)
        ]
        kwargs={
            kw.arg:seg(kw.value)
            for kw in node.keywords
            if kw.arg is not None
        }
        parser_args.append({
            "line":node.lineno,
            "flags":flags,
            "kwargs":kwargs,
            "call":seg(node),
        })

    return {
        "path":str(path),
        "sha256":sha(path),
        "main_line":main.lineno,
        "top_main_calls":top_main_calls,
        "name_main_guards":name_main_guards,
        "execute_line":execute_line,
        "wave_writer_line":wave_line,
        "continuation_writer_line":continuation_line,
        "final_pass_print_line":
            None if final_pass_print is None else final_pass_print.lineno,
        "intermediate_exits":exits,
        "branch_conditions_between_execute_and_continuation":branch_conditions,
        "parser_arguments":parser_args,
        "main_tail_excerpt":"\n".join(
            f"{i}:{lines[i-1]}"
            for i in range(
                max(1,main.end_lineno-35),
                min(len(lines),main.end_lineno)+1,
            )
        ),
        "module_tail_excerpt":"\n".join(
            f"{i}:{lines[i-1]}"
            for i in range(
                max(1,len(lines)-45),
                len(lines)+1,
            )
        ),
    }

started=obj(STARTED)
finished=obj(FINISHED)
r6r3=obj(R6R3_REPORT)

if sha(COMMAND)!=COMMAND_SHA:
    raise RuntimeError("frozen command SHA differs")
if finished.get("status")!="SUCCEEDED":
    raise RuntimeError("canary guard status differs")
if int(finished.get("return_code",-1))!=0:
    raise RuntimeError("canary guard RC differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("rerun contract differs")
if r6r3.get("classification") != \
   "WRITE_ENABLED_BUT_NO_WAVE3_CONTINUATION_FOUND_WRITER_EXECUTION_TRACE_REQUIRED":
    raise RuntimeError("R6_R3 classification differs")

raw,tokens=parse_shell(COMMAND)
layout=command_layout(tokens,WRAPPER)
wrapper_audit=source_audit(WRAPPER)
formal_audit=source_audit(FORMAL_RUNNER)

# Exact command option map.
options={}
positionals=[]
i=0
while i<len(tokens):
    token=tokens[i]
    if token.startswith("--"):
        if "=" in token:
            key,value=token.split("=",1)
            options[key]=value
        elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
            options[token]=tokens[i+1]
            i+=1
        else:
            options[token]=True
    else:
        positionals.append(token)
    i+=1

# Determine whether exact frozen command invokes the generated wrapper as the
# Python script, rather than merely mentioning it later as data.
script_candidate=layout["script_candidate"]
script_is_wrapper=(
    script_candidate is not None
    and pathlib.Path(script_candidate[1]).resolve()==WRAPPER
)

main_invoked=(
    len(wrapper_audit["name_main_guards"])>=1
    and any(
        row["contains_main_call"]
        for row in wrapper_audit["name_main_guards"]
    )
)
no_intermediate_exit=(len(wrapper_audit["intermediate_exits"])==0)

# --write parser semantics.
write_parser_rows=[
    row for row in wrapper_audit["parser_arguments"]
    if "--write" in row["flags"]
]
write_parser_store_true=(
    len(write_parser_rows)==1
    and "store_true" in write_parser_rows[0]["kwargs"].get("action","")
)
write_present=("--write" in options)

# Check for other run-mode flags in command and parser.
mode_tokens=("dry","validate","audit","check","no-write","write","execute","persist")
mode_options={
    key:value
    for key,value in options.items()
    if any(token in key.lower() for token in mode_tokens)
}
mode_parser=[
    row for row in wrapper_audit["parser_arguments"]
    if any(
        token in " ".join(row["flags"]).lower()
        for token in mode_tokens
    )
]

# The combination RC=0 + no output is only compatible with the expected
# wrapper if main is not actually invoked OR another control-flow condition
# prevents reaching both print branches/writers.
stdout_expected=(
    script_is_wrapper
    and main_invoked
    and wrapper_audit["final_pass_print_line"] is not None
)

outer_log_empty=(OUTER_RUN_LOG.stat().st_size==0)

if not script_is_wrapper:
    classification="FROZEN_COMMAND_DOES_NOT_EXECUTE_CANARY_WRAPPER_AS_PYTHON_SCRIPT"
    next_action="R46_R14_R4_R3_R3_R6_R5_REBUILD_EXECUTION_COMMAND_WITH_EXPLICIT_PYTHON_WRAPPER_INVOCATION"
elif not main_invoked:
    classification="CANARY_WRAPPER_MAIN_NOT_INVOKED_PYTHON_EXITED_ZERO_AFTER_DEFINITIONS"
    next_action="R46_R14_R4_R3_R3_R6_R5_REPAIR_CANARY_WRAPPER_MAIN_ENTRYPOINT_AND_FREEZE_NEW_FINGERPRINT"
elif wrapper_audit["intermediate_exits"]:
    classification="WRAPPER_HAS_POST_SEARCH_PRE_WRITE_EXIT_PATHS_RUNTIME_BRANCH_TRACE_REQUIRED"
    next_action="R46_R14_R4_R3_R3_R6_R5_RESOLVE_POST_SEARCH_EXIT_BRANCH"
elif stdout_expected and outer_log_empty:
    classification="WRAPPER_SHOULD_PRINT_BUT_OUTER_LOG_EMPTY_EXECUTED_PROCESS_IDENTITY_NOT_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R5_BUILD_NONEXECUTING_COMMAND_IDENTITY_AND_ENTRYPOINT_PROBE"
else:
    classification="STATIC_CONTROL_FLOW_REACHES_WRITERS_RUNTIME_INSTRUMENTATION_REQUIRED"
    next_action="R46_R14_R4_R3_R3_R6_R5_PREPARE_NEW_FINGERPRINT_INSTRUMENTED_WRITE_CANARY"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r4-main-writer-reachability-v1",
    "audit_mode":"READ_ONLY_COMMAND_IDENTITY_MAIN_ENTRYPOINT_AND_WRITER_REACHABILITY_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "canary_guard_rc_zero":True,
        "rerun_forbidden":True,
        "command_sha_exact":sha(COMMAND)==COMMAND_SHA,
        "command_script_candidate_is_exact_wrapper":script_is_wrapper,
        "wrapper_main_entrypoint_invoked":main_invoked,
        "wrapper_no_post_search_pre_write_exit":
            no_intermediate_exit,
        "write_flag_present":write_present,
        "write_parser_is_store_true":write_parser_store_true,
        "wrapper_final_pass_print_exists":
            wrapper_audit["final_pass_print_line"] is not None,
        "stdout_expected_if_main_runs":stdout_expected,
        "outer_run_log_empty":outer_log_empty,
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "command":{
        "raw":raw,
        "tokens":tokens,
        "layout":layout,
        "options":options,
        "positionals":positionals,
        "mode_options":mode_options,
    },
    "wrapper_audit":wrapper_audit,
    "formal_runner_audit":formal_audit,
    "write_parser_rows":write_parser_rows,
    "mode_parser_arguments":mode_parser,
    "source_modified":False,
    "formal_runner_modified":False,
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

layout=d["command"]["layout"]
print("COMMAND_EXECUTABLE="+str(layout["executable"]))
print("COMMAND_SCRIPT_CANDIDATE="+str(layout["script_candidate"]))
print("WRAPPER_INDEXES="+json.dumps(layout["wrapper_indexes"]))
print("ENV_ASSIGNMENT_COUNT="+str(len(layout["environment_assignments"])))
print("COMMAND_TOKEN_COUNT="+str(len(d["command"]["tokens"])))
print("COMMAND_MODE_OPTIONS="+json.dumps(d["command"]["mode_options"],sort_keys=True))

w=d["wrapper_audit"]
print("WRAPPER_MAIN_LINE="+str(w["main_line"]))
print("WRAPPER_MAIN_GUARD_COUNT="+str(len(w["name_main_guards"])))
print("WRAPPER_TOP_MAIN_CALL_COUNT="+str(len(w["top_main_calls"])))
print("EXECUTE_LINE="+str(w["execute_line"]))
print("WAVE_WRITER_LINE="+str(w["wave_writer_line"]))
print("CONTINUATION_WRITER_LINE="+str(w["continuation_writer_line"]))
print("FINAL_PASS_PRINT_LINE="+str(w["final_pass_print_line"]))
print("INTERMEDIATE_EXIT_COUNT="+str(len(w["intermediate_exits"])))

for row in w["name_main_guards"]:
    print(
        "MAIN_GUARD "
        f"line={row['line']} test={row['test']} "
        f"contains_main={str(bool(row['contains_main_call'])).lower()}"
    )

for row in w["intermediate_exits"]:
    print(
        "INTERMEDIATE_EXIT "
        f"role={row['role']} line={row['line']} expr={row['expr'][:4000]} "
        f"conditions={json.dumps(row['conditions'],sort_keys=True)}"
    )

for row in w["branch_conditions_between_execute_and_continuation"]:
    print(
        "POST_SEARCH_BRANCH "
        f"line={row['line']} test={row['test'][:4000]}"
    )

for row in d["write_parser_rows"]:
    print(
        "WRITE_PARSER "
        f"line={row['line']} kwargs={json.dumps(row['kwargs'],sort_keys=True)} "
        f"call={row['call'][:4000]}"
    )

for row in d["mode_parser_arguments"]:
    print(
        "MODE_PARSER "
        f"line={row['line']} flags={json.dumps(row['flags'])} "
        f"kwargs={json.dumps(row['kwargs'],sort_keys=True)}"
    )

print("MODULE_TAIL_BEGIN")
print(w["module_tail_excerpt"])
print("MODULE_TAIL_END")
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R4_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_COMMAND_IDENTITY_MAIN_ENTRYPOINT_AND_WRITER_REACHABILITY_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "CANARY_ALREADY_EXECUTED=true"
  echo "CANARY_RC=0"
  echo "RERUN_PERMITTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |COMMAND_EXECUTABLE|COMMAND_SCRIPT_CANDIDATE|WRAPPER_INDEXES|ENV_ASSIGNMENT_COUNT|COMMAND_TOKEN_COUNT|COMMAND_MODE_OPTIONS|WRAPPER_MAIN_LINE|WRAPPER_MAIN_GUARD_COUNT|WRAPPER_TOP_MAIN_CALL_COUNT|EXECUTE_LINE|WAVE_WRITER_LINE|CONTINUATION_WRITER_LINE|FINAL_PASS_PRINT_LINE|INTERMEDIATE_EXIT_COUNT|MAIN_GUARD |INTERMEDIATE_EXIT |POST_SEARCH_BRANCH |WRITE_PARSER |MODE_PARSER )' \
    "$DETAILS" || true

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
