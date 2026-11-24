#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R3_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_freeze_gpu3_env_bound_canary_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r3_gpu3_env_bound_freeze.json"
MANIFEST="$OUT/r46_r14_gpu3_env_bound_canary_manifest.json"
COMMAND_NEW="$OUT/r46_r14_gpu3_env_bound_small_canary_command.sh"

FAILED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
FAILED_GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$FAILED_COMMAND_SHA"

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

GPU_AUDIT_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R2_R1_trace_gpu_binding_contract_projectwide_*'
)"
PREV_FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R5_prove_noop_and_freeze_corrected_canary_*'
)"
FAILED_CANARY_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_execute_corrected_gpu3_canary_*'
)"

for pair in \
  "GPU_AUDIT:$GPU_AUDIT_DIR" \
  "PREV_FREEZE:$PREV_FREEZE_DIR" \
  "FAILED_CANARY:$FAILED_CANARY_DIR"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_DIR_NOT_FOUND"
done

GPU_AUDIT="$GPU_AUDIT_DIR/r46_r14_r4_r3_r3_r6_r6_r2_r1_gpu_binding_contract.json"
FAILED_COMMAND="$PREV_FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_command.sh"
PREV_MANIFEST="$PREV_FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_manifest.json"
FAILED_STARTED="$FAILED_GUARD/started.json"
FAILED_FINISHED="$FAILED_GUARD/finished.json"
FAILED_RUN_LOG="$FAILED_CANARY_DIR/corrected_canary_execution.log"

SNAPSHOT_MANIFEST="$(
  "$PYTHON" - "$PREV_MANIFEST" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["corrected_command"]["snapshot_manifest_path"])
PY
)"

for f in "$GPU_AUDIT" "$FAILED_COMMAND" "$PREV_MANIFEST" \
         "$FAILED_STARTED" "$FAILED_FINISHED" "$FAILED_RUN_LOG" \
         "$SNAPSHOT_MANIFEST" "$WRAPPER" "$PATCHED_SOURCE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

FAILED_COMMAND_OBSERVED_SHA="$(sha256sum "$FAILED_COMMAND" | awk '{print $1}')"
WRAPPER_SHA="$(sha256sum "$WRAPPER" | awk '{print $1}')"
PATCH_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"
SNAPSHOT_MANIFEST_SHA="$(sha256sum "$SNAPSHOT_MANIFEST" | awk '{print $1}')"

[ "$FAILED_COMMAND_OBSERVED_SHA" = "$FAILED_COMMAND_SHA" ] \
  || fail 2 "FAILED_COMMAND_SHA_DIFFERS:$FAILED_COMMAND_OBSERVED_SHA"
[ "$WRAPPER_SHA" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS:$WRAPPER_SHA"
[ "$PATCH_SHA" = "$EXPECTED_PATCH_SHA" ] \
  || fail 2 "PATCH_SHA_DIFFERS:$PATCH_SHA"
[ "$SNAPSHOT_MANIFEST_SHA" = "$EXPECTED_SNAPSHOT_MANIFEST_SHA" ] \
  || fail 2 "SNAPSHOT_MANIFEST_SHA_DIFFERS:$SNAPSHOT_MANIFEST_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$GPU_AUDIT" "$FAILED_COMMAND" \
  "$PREV_MANIFEST" "$FAILED_STARTED" "$FAILED_FINISHED" \
  "$FAILED_RUN_LOG" "$SNAPSHOT_MANIFEST" "$WRAPPER" \
  "$COMMAND_NEW" "$MANIFEST" \
  >"$REPORT" <<'PY'
from __future__ import annotations
import hashlib,json,os,pathlib,re,shlex,sys

P=pathlib.Path(sys.argv[1]).resolve()
PYTHON=pathlib.Path(sys.argv[2]).resolve()
GPU_AUDIT=pathlib.Path(sys.argv[3]).resolve()
FAILED_COMMAND=pathlib.Path(sys.argv[4]).resolve()
PREV_MANIFEST=pathlib.Path(sys.argv[5]).resolve()
FAILED_STARTED=pathlib.Path(sys.argv[6]).resolve()
FAILED_FINISHED=pathlib.Path(sys.argv[7]).resolve()
FAILED_RUN_LOG=pathlib.Path(sys.argv[8]).resolve()
SNAPSHOT_MANIFEST=pathlib.Path(sys.argv[9]).resolve()
WRAPPER=pathlib.Path(sys.argv[10]).resolve()
COMMAND_NEW=pathlib.Path(sys.argv[11]).resolve()
MANIFEST=pathlib.Path(sys.argv[12]).resolve()

FAILED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

def obj(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def statements(raw):
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    out=[]
    for lineno,line in enumerate(joined.splitlines(),1):
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        out.append({
            "logical_line":lineno,
            "raw":stripped,
            "tokens":shlex.split(stripped,comments=True,posix=True),
        })
    return out

def parse_options(tokens,start=0):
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

gpu_audit=obj(GPU_AUDIT)
prev_manifest=obj(PREV_MANIFEST)
failed_started=obj(FAILED_STARTED)
failed_finished=obj(FAILED_FINISHED)
snapshot_manifest=obj(SNAPSHOT_MANIFEST)

if gpu_audit.get("classification")!="MISSING_CUDA_VISIBLE_DEVICES_3_BINDING_ROOT_CAUSE_PROVEN":
    raise RuntimeError("GPU root-cause classification differs")

checks=gpu_audit.get("checks") or {}
required_true=(
    "failed_command_sha_exact",
    "failed_guard_rc_1",
    "rerun_forbidden",
    "wrapper_fail_json_exact",
    "requested_physical_gpu_id_3",
    "physical_gpu3_present",
    "exact_error_source_site_found_projectwide",
    "exact_error_source_mentions_cuda_visible_devices",
    "partial_real_artifact_absent",
    "wave3_continuation_absent",
)
for key in required_true:
    if checks.get(key) is not True:
        raise RuntimeError(f"GPU root-cause prerequisite false: {key}")
if checks.get("command_cuda_visible_devices_exact_3") is not False:
    raise RuntimeError("failed command unexpectedly has exact CUDA binding")

if sha(FAILED_COMMAND)!=FAILED_COMMAND_SHA:
    raise RuntimeError("failed command SHA differs")
if sha(WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("wrapper SHA differs")
if sha(SNAPSHOT_MANIFEST)!=EXPECTED_SNAPSHOT_MANIFEST_SHA:
    raise RuntimeError("snapshot manifest SHA differs")
if failed_finished.get("status")!="FAILED" or int(failed_finished.get("return_code",-1))!=1:
    raise RuntimeError("failed guard state differs")
if failed_finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")

# Confirm exact failure reason.
fail_payloads=[]
for line in FAILED_RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines():
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fail_payloads.append(value)
if len(fail_payloads)!=1:
    raise RuntimeError("failed wrapper FAIL JSON count differs")
if fail_payloads[0].get("reason")!="exactly the requested physical GPU must be visible":
    raise RuntimeError("failed wrapper reason differs")

# Recover exact exec payload.
old_statements=statements(FAILED_COMMAND.read_text(encoding="utf-8",errors="ignore"))
exec_rows=[row for row in old_statements if row["tokens"] and row["tokens"][0]=="exec"]
if len(exec_rows)!=1:
    raise RuntimeError(f"failed command exec count={len(exec_rows)}")
exec_tokens=exec_rows[0]["tokens"]
if pathlib.Path(exec_tokens[1]).resolve()!=PYTHON:
    raise RuntimeError("failed command Python differs")
if pathlib.Path(exec_tokens[2]).resolve()!=WRAPPER:
    raise RuntimeError("failed command wrapper differs")
payload_args=exec_tokens[3:]
options=parse_options(exec_tokens,3)

for key,expected in (
    ("--project-root",str(P)),
    ("--simulations-per-root","1"),
    ("--physical-gpu-id","3"),
    ("--latest-snapshot-manifest",str(SNAPSHOT_MANIFEST)),
):
    if options.get(key)!=expected:
        raise RuntimeError(f"failed command option differs: {key}")
if options.get("--write") is not True:
    raise RuntimeError("failed command --write absent")

# Confirm immutable 10 wave-2 sources.
rows=snapshot_manifest.get("root_snapshots")
if not isinstance(rows,dict) or len(rows)!=10:
    raise RuntimeError("snapshot manifest root inventory differs")
for root_id,row in sorted(rows.items()):
    path=pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"source snapshot missing: {root_id}")
    if sha(path)!=str(row["sha256"]):
        raise RuntimeError(f"source snapshot SHA differs: {root_id}")
    if int(row["wave_index"])!=2:
        raise RuntimeError(f"source snapshot wave differs: {root_id}")

# New command: the ONLY semantic change is exact GPU visibility.
rendered=" \\\n  ".join(
    shlex.quote(token)
    for token in ["exec",str(PYTHON),str(WRAPPER),*payload_args]
)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# Exact physical GPU3 binding required by audit_physical_gpu_binding().\n"
    "export CUDA_VISIBLE_DEVICES=3\n\n"
    +rendered+"\n"
)
COMMAND_NEW.write_text(command_text,encoding="utf-8")
COMMAND_NEW.chmod(0o750)
new_sha=sha(COMMAND_NEW)
if new_sha==FAILED_COMMAND_SHA:
    raise RuntimeError("new command fingerprint did not change")

new_guard=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/new_sha
if new_guard.exists():
    raise RuntimeError(f"new execution guard already exists: {new_guard}")

# Reparse and prove exact delta.
new_statements=statements(command_text)
exports=[row for row in new_statements if row["tokens"] and row["tokens"][0]=="export"]
new_exec=[row for row in new_statements if row["tokens"] and row["tokens"][0]=="exec"]
if len(exports)!=1 or exports[0]["tokens"]!=["export","CUDA_VISIBLE_DEVICES=3"]:
    raise RuntimeError("new CUDA export contract differs")
if len(new_exec)!=1:
    raise RuntimeError("new exec statement count differs")
new_tokens=new_exec[0]["tokens"]
if pathlib.Path(new_tokens[1]).resolve()!=PYTHON:
    raise RuntimeError("new exec Python differs")
if pathlib.Path(new_tokens[2]).resolve()!=WRAPPER:
    raise RuntimeError("new exec wrapper differs")
if new_tokens[3:]!=payload_args:
    raise RuntimeError("payload changed beyond GPU environment binding")

manifest={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r3-gpu3-env-bound-canary-freeze-v1",
    "freeze_only":True,
    "failed_fingerprint":{
        "command_sha256":FAILED_COMMAND_SHA,
        "guard_path":str(FAILED_STARTED.parent),
        "return_code":1,
        "failure_reason":"exactly the requested physical GPU must be visible",
        "rerun_permitted":False,
        "mcts_search_executed":False,
        "partial_real_artifact_present":False,
        "wave3_continuation_present":False,
    },
    "new_command":{
        "path":str(COMMAND_NEW),
        "sha256":new_sha,
        "execution_guard_path":str(new_guard),
        "execution_guard_absent":True,
        "cuda_visible_devices":"3",
        "physical_gpu_id":3,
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
        "write_enabled":True,
        "payload_identical_to_failed_command_except_gpu_env":True,
    },
    "safe_to_execute_new_fingerprint":True,
}
MANIFEST.write_text(json.dumps(manifest,indent=2,sort_keys=True),encoding="utf-8")

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r3-gpu3-env-bound-freeze-audit-v1",
    "audit_mode":"FREEZE_ONLY_NEW_GPU3_ENV_BOUND_CANARY_NO_GPU",
    "classification":"GPU3_ENV_BOUND_CANARY_NEW_FINGERPRINT_FROZEN",
    "next_action":"R46_R14_R4_R3_R3_R6_R6_R4_EXECUTE_GPU3_ENV_BOUND_CANARY_EXACTLY_ONCE",
    "checks":{
        "gpu_binding_root_cause_proven":True,
        "failed_fingerprint_rerun_forbidden":True,
        "failed_search_not_executed":True,
        "failed_partial_artifact_absent":True,
        "failed_wave3_continuation_absent":True,
        "physical_gpu3_present":True,
        "new_cuda_visible_devices_exact_3":True,
        "new_physical_gpu_id_3":True,
        "new_exec_python_exact":True,
        "new_exec_wrapper_exact":True,
        "new_payload_identical_except_gpu_env":True,
        "new_latest_snapshot_binding_exact":True,
        "new_simulations_per_root_1":True,
        "new_total_simulations_10":True,
        "new_write_enabled":True,
        "new_guard_absent":True,
        "cuda_hidden_for_freeze":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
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
old=m["failed_fingerprint"]
new=m["new_command"]
print("FAILED_COMMAND_SHA256="+old["command_sha256"])
print("FAILED_RETURN_CODE="+str(old["return_code"]))
print("FAILED_REASON="+old["failure_reason"])
print("FAILED_RERUN_PERMITTED="+str(bool(old["rerun_permitted"])).lower())
print("FAILED_MCTS_SEARCH_EXECUTED="+str(bool(old["mcts_search_executed"])).lower())
print("NEW_COMMAND_SHA256="+new["sha256"])
print("NEW_COMMAND="+new["path"])
print("NEW_EXECUTION_GUARD="+new["execution_guard_path"])
print("NEW_CUDA_VISIBLE_DEVICES="+new["cuda_visible_devices"])
print("NEW_PHYSICAL_GPU_ID="+str(new["physical_gpu_id"]))
print("NEW_SOURCE_WAVE_INDEX="+str(new["source_wave_index"]))
print("NEW_EXPECTED_WAVE_INDEX="+str(new["expected_wave_index"]))
print("NEW_ROOT_COUNT="+str(new["root_count"]))
print("NEW_SIMULATIONS_PER_ROOT="+str(new["simulations_per_root"]))
print("NEW_TOTAL_SIMULATIONS="+str(new["total_simulations"]))
print("NEW_WRITE_ENABLED="+str(bool(new["write_enabled"])).lower())
print("NEW_PAYLOAD_IDENTICAL_EXCEPT_GPU_ENV="+str(bool(new["payload_identical_to_failed_command_except_gpu_env"])).lower())
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R3_R1_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=FREEZE_ONLY_NEW_GPU3_ENV_BOUND_CANARY_NO_GPU"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "FAILED_FINGERPRINT_RERUN_PERMITTED=false"
  echo "PREVIOUS_R6_R6_R3_FAILURE=UNDEFINED_FAILED_GUARD_IN_EMBEDDED_PYTHON"
  echo "FAILED_GUARD_BINDING=FAILED_STARTED.parent"
  grep -E \
'^(NEXT_ACTION|CHECK |FAILED_COMMAND_SHA256|FAILED_RETURN_CODE|FAILED_REASON|FAILED_RERUN_PERMITTED|FAILED_MCTS_SEARCH_EXECUTED|NEW_COMMAND_SHA256|NEW_COMMAND|NEW_EXECUTION_GUARD|NEW_CUDA_VISIBLE_DEVICES|NEW_PHYSICAL_GPU_ID|NEW_SOURCE_WAVE_INDEX|NEW_EXPECTED_WAVE_INDEX|NEW_ROOT_COUNT|NEW_SIMULATIONS_PER_ROOT|NEW_TOTAL_SIMULATIONS|NEW_WRITE_ENABLED|NEW_PAYLOAD_IDENTICAL_EXCEPT_GPU_ENV)' \
    "$OUT/details.txt" || true
  echo "MANIFEST=$MANIFEST"
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
