#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R5"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_prove_noop_and_freeze_corrected_canary_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r5_corrected_canary_freeze.json"
COMMAND_NEW="$OUT/r46_r14_corrected_small_gpu3_canary_command.sh"
MANIFEST_NEW="$OUT/r46_r14_corrected_small_gpu3_canary_manifest.json"

OLD_COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
OLD_GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$OLD_COMMAND_SHA"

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
R6R4_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R4_trace_main_and_writer_reachability_*'
)"

for pair in \
  "FREEZE:$FREEZE_DIR" \
  "CANARY:$CANARY_DIR" \
  "R6R4:$R6R4_DIR"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_DIR_NOT_FOUND"
done

OLD_COMMAND="$FREEZE_DIR/r46_r14_small_gpu3_canary_command.sh"
SNAPSHOT_MANIFEST="$FREEZE_DIR/r46_r14_latest_snapshot_canary_manifest.json"
PRESTATE="$CANARY_DIR/pre_execution_state.json"
POSTSTATE="$CANARY_DIR/post_execution_state.json"
RUN_LOG="$CANARY_DIR/canary_execution.log"
OLD_STARTED="$OLD_GUARD/started.json"
OLD_FINISHED="$OLD_GUARD/finished.json"
R6R4_REPORT="$R6R4_DIR/r46_r14_r4_r3_r3_r6_r4_main_writer_reachability.json"

for f in "$OLD_COMMAND" "$SNAPSHOT_MANIFEST" "$PRESTATE" "$POSTSTATE" \
         "$OLD_STARTED" "$OLD_FINISHED" "$R6R4_REPORT" \
         "$WRAPPER" "$PATCHED_SOURCE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done
[ -e "$RUN_LOG" ] || fail 2 "RUN_LOG_NOT_FOUND:$RUN_LOG"

OLD_COMMAND_OBSERVED_SHA="$(sha256sum "$OLD_COMMAND" | awk '{print $1}')"
WRAPPER_SHA="$(sha256sum "$WRAPPER" | awk '{print $1}')"
PATCH_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"
SNAPSHOT_MANIFEST_SHA="$(sha256sum "$SNAPSHOT_MANIFEST" | awk '{print $1}')"

[ "$OLD_COMMAND_OBSERVED_SHA" = "$OLD_COMMAND_SHA" ] \
  || fail 2 "OLD_COMMAND_SHA_DIFFERS:$OLD_COMMAND_OBSERVED_SHA"
[ "$WRAPPER_SHA" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS:$WRAPPER_SHA"
[ "$PATCH_SHA" = "$EXPECTED_PATCH_SHA" ] \
  || fail 2 "PATCH_SHA_DIFFERS:$PATCH_SHA"
[ "$SNAPSHOT_MANIFEST_SHA" = "$EXPECTED_SNAPSHOT_MANIFEST_SHA" ] \
  || fail 2 "SNAPSHOT_MANIFEST_SHA_DIFFERS:$SNAPSHOT_MANIFEST_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$OLD_COMMAND" "$SNAPSHOT_MANIFEST" \
  "$PRESTATE" "$POSTSTATE" "$RUN_LOG" "$OLD_STARTED" "$OLD_FINISHED" \
  "$R6R4_REPORT" "$WRAPPER" "$COMMAND_NEW" "$MANIFEST_NEW" \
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
PYTHON=pathlib.Path(sys.argv[2]).resolve()
OLD_COMMAND=pathlib.Path(sys.argv[3]).resolve()
SNAPSHOT_MANIFEST=pathlib.Path(sys.argv[4]).resolve()
PRESTATE=pathlib.Path(sys.argv[5]).resolve()
POSTSTATE=pathlib.Path(sys.argv[6]).resolve()
RUN_LOG=pathlib.Path(sys.argv[7]).resolve()
OLD_STARTED=pathlib.Path(sys.argv[8]).resolve()
OLD_FINISHED=pathlib.Path(sys.argv[9]).resolve()
R6R4_REPORT=pathlib.Path(sys.argv[10]).resolve()
WRAPPER=pathlib.Path(sys.argv[11]).resolve()
COMMAND_NEW=pathlib.Path(sys.argv[12]).resolve()
MANIFEST_NEW=pathlib.Path(sys.argv[13]).resolve()

OLD_COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def logical_shell_statements(raw:str):
    # Join only explicit line continuations. Preserve ordinary newlines because
    # they delimit shell commands in these frozen command files.
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    rows=[]
    for lineno,line in enumerate(joined.splitlines(),1):
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        # These frozen files do not intentionally place multiple executable
        # commands on one line. Reject semicolon/background syntax rather than
        # trying to reinterpret it.
        lexer=shlex.shlex(stripped,posix=True)
        lexer.whitespace_split=True
        lexer.commenters="#"
        lexer.punctuation_chars if hasattr(lexer,"punctuation_chars") else None
        tokens=list(lexer)
        if tokens:
            rows.append({
                "logical_line":lineno,
                "raw":stripped,
                "tokens":tokens,
            })
    return rows

def parse_options(tokens):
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
    return options,positionals

def count_project_mcts_post_artifacts():
    # Only exact canary shape. This confirms the malformed command left no
    # persisted wave-3 continuation.
    root=P/"cache"/"interleaved_mcts_continuations"
    rows=[]
    if root.is_dir():
        for path in root.glob("*.json"):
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
                rows.append(str(path.resolve()))
    return sorted(rows)

started=obj(OLD_STARTED)
finished=obj(OLD_FINISHED)
r6r4=obj(R6R4_REPORT)
pre=obj(PRESTATE)
post=obj(POSTSTATE)
snapshot_manifest=obj(SNAPSHOT_MANIFEST)

if sha(OLD_COMMAND)!=OLD_COMMAND_SHA:
    raise RuntimeError("old command SHA differs")
if sha(WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("wrapper SHA differs")
if sha(SNAPSHOT_MANIFEST)!=EXPECTED_SNAPSHOT_MANIFEST_SHA:
    raise RuntimeError("snapshot manifest SHA differs")
if finished.get("status")!="SUCCEEDED" or int(finished.get("return_code",-1))!=0:
    raise RuntimeError("old guard does not record shell RC=0")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("old fingerprint rerun contract differs")
if r6r4.get("classification") != \
   "FROZEN_COMMAND_DOES_NOT_EXECUTE_CANARY_WRAPPER_AS_PYTHON_SCRIPT":
    raise RuntimeError("R6_R4 classification differs")
if RUN_LOG.stat().st_size!=0:
    raise RuntimeError("old outer run log unexpectedly nonempty")
if int(pre.get("root_count",-1))!=10:
    raise RuntimeError("old prestate root count differs")

raw=OLD_COMMAND.read_text(encoding="utf-8",errors="ignore")
statements=logical_shell_statements(raw)

# We expect exactly two executable shell statements:
#   1) set -euo pipefail
#   2) malformed set -euo pipefail <python> <wrapper> ...
set_statements=[
    row for row in statements
    if row["tokens"] and row["tokens"][0]=="set"
]

wrapper_occurrences=[]
for sidx,row in enumerate(statements):
    for tidx,token in enumerate(row["tokens"]):
        try:
            is_wrapper=(
                token.startswith("/")
                and pathlib.Path(token).resolve()==WRAPPER
            )
        except Exception:
            is_wrapper=False
        if is_wrapper:
            wrapper_occurrences.append((sidx,tidx))

if len(wrapper_occurrences)!=1:
    raise RuntimeError(
        f"wrapper token occurrence count={len(wrapper_occurrences)}"
    )

wrapper_statement_index,wrapper_token_index=wrapper_occurrences[0]
wrapper_statement=statements[wrapper_statement_index]
tokens=wrapper_statement["tokens"]

malformed_set_prefix=(
    len(tokens)>=5
    and tokens[0]=="set"
    and tokens[1]=="-euo"
    and tokens[2]=="pipefail"
)
if not malformed_set_prefix:
    raise RuntimeError(
        "wrapper-containing statement is not malformed set prefix: "
        +json.dumps(tokens[:8])
    )

# Locate intended Python token immediately before wrapper. The freeze generator
# preserved it as a positional argument to `set`.
python_token=tokens[wrapper_token_index-1] if wrapper_token_index>0 else None
python_token_path=None
if isinstance(python_token,str) and python_token.startswith("/"):
    candidate=pathlib.Path(python_token)
    if candidate.exists():
        python_token_path=candidate.resolve()

python_payload_identity=(
    python_token_path is not None
    and python_token_path==PYTHON
)
if not python_payload_identity:
    raise RuntimeError(
        f"payload Python token differs: {python_token!r} expected={PYTHON}"
    )

intended_args=tokens[wrapper_token_index+1:]
options,positionals=parse_options(intended_args)

# Hard canary contract.
if options.get("--project-root")!=str(P):
    raise RuntimeError("corrected payload project root differs")
if options.get("--simulations-per-root")!="1":
    raise RuntimeError("corrected payload simulations/root differs")
if options.get("--physical-gpu-id")!="3":
    raise RuntimeError("corrected payload physical GPU differs")
if "--write" not in options or options["--write"] is not True:
    raise RuntimeError("corrected payload write flag absent")
if options.get("--latest-snapshot-manifest")!=str(SNAPSHOT_MANIFEST):
    raise RuntimeError("corrected payload latest snapshot manifest differs")

if any(
    token in intended_args
    for token in ("set","nohup","disown","&")
):
    raise RuntimeError("shell control token leaked into intended Python args")

# Confirm source snapshots are still immutable and source wave is 2.
rows=snapshot_manifest.get("root_snapshots")
if not isinstance(rows,dict) or len(rows)!=10:
    raise RuntimeError("snapshot manifest root inventory differs")
source_snapshot_unchanged={}
for root_id,row in sorted(rows.items()):
    path=pathlib.Path(row["path"]).resolve()
    source_snapshot_unchanged[root_id]=(
        path.is_file()
        and sha(path)==str(row["sha256"])
        and int(row["wave_index"])==2
    )
if not all(source_snapshot_unchanged.values()):
    raise RuntimeError("source snapshot changed after malformed command")

old_wave3=count_project_mcts_post_artifacts()
if old_wave3:
    raise RuntimeError(
        "a wave-3 continuation exists despite no-op proof: "
        +json.dumps(old_wave3)
    )

# Strong no-op proof. Bash `set -euo pipefail ARG...` sets shell options and
# positional parameters; it does not execute ARG as a subprocess.
no_op_proven=(
    malformed_set_prefix
    and python_payload_identity
    and RUN_LOG.stat().st_size==0
    and not old_wave3
    and all(source_snapshot_unchanged.values())
)

if not no_op_proven:
    raise RuntimeError("malformed old canary no-op contract not fully proven")

# Build corrected command from the recovered exact Python payload.
corrected_tokens=[
    "exec",
    str(PYTHON),
    str(WRAPPER),
    *intended_args,
]
rendered=" \\\n  ".join(shlex.quote(token) for token in corrected_tokens)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# Corrected R46_R14 GPU3 canary. The prior fingerprint was a shell no-op:\n"
    "# Python/wrapper tokens were positional arguments to `set`, not executed.\n"
    "# This command explicitly execs the audited Python wrapper.\n"
    +rendered
    +"\n"
)
COMMAND_NEW.write_text(command_text,encoding="utf-8")
COMMAND_NEW.chmod(0o750)
new_sha=sha(COMMAND_NEW)

if new_sha==OLD_COMMAND_SHA:
    raise RuntimeError("corrected command fingerprint did not change")

new_guard=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/new_sha
if new_guard.exists():
    raise RuntimeError(
        f"corrected command guard already exists: {new_guard}"
    )

# Parse corrected shell statement to prove exact exec identity.
new_statements=logical_shell_statements(command_text)
exec_rows=[
    row for row in new_statements
    if row["tokens"] and row["tokens"][0]=="exec"
]
if len(exec_rows)!=1:
    raise RuntimeError(
        f"corrected exec statement count={len(exec_rows)}"
    )
exec_tokens=exec_rows[0]["tokens"]
if (
    len(exec_tokens)<3
    or pathlib.Path(exec_tokens[1]).resolve()!=PYTHON
    or pathlib.Path(exec_tokens[2]).resolve()!=WRAPPER
):
    raise RuntimeError("corrected exec Python/wrapper identity differs")

new_options,_=parse_options(exec_tokens[3:])
for key,expected in (
    ("--project-root",str(P)),
    ("--simulations-per-root","1"),
    ("--physical-gpu-id","3"),
    ("--latest-snapshot-manifest",str(SNAPSHOT_MANIFEST)),
):
    if new_options.get(key)!=expected:
        raise RuntimeError(f"corrected command option differs: {key}")
if new_options.get("--write") is not True:
    raise RuntimeError("corrected command lacks --write")

manifest={
    "contract":"r46-r14-r4-r3-r3-r6-r5-corrected-canary-freeze-v1",
    "freeze_only":True,
    "old_fingerprint":{
        "command_path":str(OLD_COMMAND),
        "command_sha256":OLD_COMMAND_SHA,
        "guard_path":str(OLD_STARTED.parent),
        "shell_return_code":0,
        "rerun_permitted":False,
        "semantic_classification":"MALFORMED_SET_POSITIONAL_ARGUMENT_NOOP",
        "mcts_search_executed":False,
        "gpu_mcts_executed":False,
    },
    "no_op_proof":{
        "statement_count":len(statements),
        "set_statement_count":len(set_statements),
        "wrapper_statement_index":wrapper_statement_index,
        "wrapper_token_index":wrapper_token_index,
        "wrapper_statement_tokens":tokens,
        "python_payload_token":python_token,
        "python_payload_identity_exact":python_payload_identity,
        "outer_run_log_empty":RUN_LOG.stat().st_size==0,
        "wave3_continuation_count":len(old_wave3),
        "source_snapshots_unchanged_all_10":
            all(source_snapshot_unchanged.values()),
    },
    "corrected_command":{
        "path":str(COMMAND_NEW),
        "sha256":new_sha,
        "execution_guard_path":str(new_guard),
        "execution_guard_absent":not new_guard.exists(),
        "python_path":str(PYTHON),
        "wrapper_path":str(WRAPPER),
        "wrapper_sha256":sha(WRAPPER),
        "snapshot_manifest_path":str(SNAPSHOT_MANIFEST),
        "snapshot_manifest_sha256":sha(SNAPSHOT_MANIFEST),
        "source_wave_index":2,
        "expected_wave_index":3,
        "root_count":10,
        "simulations_per_root":1,
        "total_simulations":10,
        "physical_gpu_id":3,
        "write_enabled":True,
    },
    "safe_to_execute_corrected_fingerprint":True,
}
MANIFEST_NEW.write_text(
    json.dumps(manifest,indent=2,sort_keys=True),
    encoding="utf-8",
)

report={
    "contract":"r46-r14-r4-r3-r3-r6-r5-noop-proof-and-corrected-freeze-v1",
    "audit_mode":"READ_ONLY_OLD_FINGERPRINT_NOOP_PROOF_AND_NEW_COMMAND_FREEZE",
    "classification":
        "OLD_CANARY_FINGERPRINT_PROVEN_SHELL_NOOP_CORRECTED_CANARY_FROZEN",
    "next_action":
        "R46_R14_R4_R3_R3_R6_R6_EXECUTE_CORRECTED_SMALL_GPU3_CANARY_EXACTLY_ONCE",
    "checks":{
        "old_command_sha_exact":True,
        "old_guard_rc_zero":True,
        "old_rerun_forbidden":True,
        "old_wrapper_was_argument_to_set_not_executable":True,
        "old_python_payload_identity_exact":python_payload_identity,
        "old_outer_run_log_empty":RUN_LOG.stat().st_size==0,
        "old_wave3_continuation_absent":not old_wave3,
        "old_source_snapshots_unchanged_all_10":
            all(source_snapshot_unchanged.values()),
        "old_gpu_mcts_not_executed":no_op_proven,
        "corrected_command_has_single_exec":len(exec_rows)==1,
        "corrected_exec_python_exact":True,
        "corrected_exec_wrapper_exact":True,
        "corrected_write_enabled":True,
        "corrected_simulations_per_root_1":True,
        "corrected_physical_gpu3":True,
        "corrected_latest_snapshot_binding_exact":True,
        "corrected_guard_absent":not new_guard.exists(),
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "old_shell_statements":statements,
    "manifest":manifest,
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

"$PYTHON" - "$REPORT" >"$OUT/details.txt" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

m=d["manifest"]
old=m["old_fingerprint"]
new=m["corrected_command"]

print("OLD_COMMAND_SHA256="+old["command_sha256"])
print("OLD_SEMANTIC_CLASSIFICATION="+old["semantic_classification"])
print("OLD_MCTS_SEARCH_EXECUTED="+str(bool(old["mcts_search_executed"])).lower())
print("OLD_GPU_MCTS_EXECUTED="+str(bool(old["gpu_mcts_executed"])).lower())
print("OLD_RERUN_PERMITTED="+str(bool(old["rerun_permitted"])).lower())

proof=m["no_op_proof"]
print("OLD_SHELL_STATEMENT_COUNT="+str(proof["statement_count"]))
print("OLD_SET_STATEMENT_COUNT="+str(proof["set_statement_count"]))
print("OLD_WRAPPER_STATEMENT_INDEX="+str(proof["wrapper_statement_index"]))
print("OLD_WRAPPER_TOKEN_INDEX="+str(proof["wrapper_token_index"]))
print("OLD_PYTHON_PAYLOAD_TOKEN="+str(proof["python_payload_token"]))
print("OLD_WAVE3_CONTINUATION_COUNT="+str(proof["wave3_continuation_count"]))

print("NEW_COMMAND_SHA256="+new["sha256"])
print("NEW_COMMAND="+new["path"])
print("NEW_EXECUTION_GUARD="+new["execution_guard_path"])
print("NEW_SOURCE_WAVE_INDEX="+str(new["source_wave_index"]))
print("NEW_EXPECTED_WAVE_INDEX="+str(new["expected_wave_index"]))
print("NEW_ROOT_COUNT="+str(new["root_count"]))
print("NEW_SIMULATIONS_PER_ROOT="+str(new["simulations_per_root"]))
print("NEW_TOTAL_SIMULATIONS="+str(new["total_simulations"]))
print("NEW_PHYSICAL_GPU_ID="+str(new["physical_gpu_id"]))
print("NEW_WRITE_ENABLED="+str(bool(new["write_enabled"])).lower())
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R5_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_OLD_FINGERPRINT_NOOP_PROOF_AND_NEW_COMMAND_FREEZE"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "OLD_FINGERPRINT_RERUN_PERMITTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |OLD_COMMAND_SHA256|OLD_SEMANTIC_CLASSIFICATION|OLD_MCTS_SEARCH_EXECUTED|OLD_GPU_MCTS_EXECUTED|OLD_RERUN_PERMITTED|OLD_SHELL_STATEMENT_COUNT|OLD_SET_STATEMENT_COUNT|OLD_WRAPPER_STATEMENT_INDEX|OLD_WRAPPER_TOKEN_INDEX|OLD_PYTHON_PAYLOAD_TOKEN|OLD_WAVE3_CONTINUATION_COUNT|NEW_COMMAND_SHA256|NEW_COMMAND|NEW_EXECUTION_GUARD|NEW_SOURCE_WAVE_INDEX|NEW_EXPECTED_WAVE_INDEX|NEW_ROOT_COUNT|NEW_SIMULATIONS_PER_ROOT|NEW_TOTAL_SIMULATIONS|NEW_PHYSICAL_GPU_ID|NEW_WRITE_ENABLED)' \
    "$OUT/details.txt" || true

  echo "MANIFEST=$MANIFEST_NEW"
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
