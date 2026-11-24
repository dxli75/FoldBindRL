#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R6"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_snapshot_binding_and_freeze_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r6_snapshot_binding_patch.json"
MANIFEST="$OUT/r46_r14_snapshot_binding_canary_manifest.json"
COMMAND_NEW="$OUT/r46_r14_snapshot_binding_gpu3_canary_command.sh"

OLD_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
NEW_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_binding_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

EXPECTED_OLD_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
FAILED_COMMAND_SHA="bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4"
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

BIND_AUDIT_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R5_audit_snapshot_workplan_checkpoint_binding_*'
)"
FAILED_FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R3_R1_freeze_gpu3_env_bound_canary_*'
)"
FAILED_RUN_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4_execute_gpu3_env_bound_canary_*'
)"

for pair in \
  "BIND_AUDIT:$BIND_AUDIT_DIR" \
  "FAILED_FREEZE:$FAILED_FREEZE_DIR" \
  "FAILED_RUN:$FAILED_RUN_DIR"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_DIR_NOT_FOUND"
done

BIND_AUDIT="$BIND_AUDIT_DIR/r46_r14_r4_r3_r3_r6_r6_r5_binding_audit.json"
FAILED_COMMAND="$FAILED_FREEZE_DIR/r46_r14_gpu3_env_bound_small_canary_command.sh"
FAILED_RUN_LOG="$FAILED_RUN_DIR/gpu3_env_bound_canary.log"
FAILED_STARTED="$FAILED_GUARD/started.json"
FAILED_FINISHED="$FAILED_GUARD/finished.json"

for f in "$BIND_AUDIT" "$FAILED_COMMAND" "$FAILED_RUN_LOG" \
         "$FAILED_STARTED" "$FAILED_FINISHED" "$OLD_WRAPPER" "$FORMAL_RUNNER" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ ! -e "$NEW_WRAPPER" ] || fail 2 "NEW_CANARY_WRAPPER_ALREADY_EXISTS:$NEW_WRAPPER"

OLD_WRAPPER_SHA="$(sha256sum "$OLD_WRAPPER" | awk '{print $1}')"
FORMAL_RUNNER_SHA_BEFORE="$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')"
FAILED_COMMAND_OBSERVED_SHA="$(sha256sum "$FAILED_COMMAND" | awk '{print $1}')"

[ "$OLD_WRAPPER_SHA" = "$EXPECTED_OLD_WRAPPER_SHA" ] \
  || fail 2 "OLD_WRAPPER_SHA_DIFFERS:$OLD_WRAPPER_SHA"
[ "$FAILED_COMMAND_OBSERVED_SHA" = "$FAILED_COMMAND_SHA" ] \
  || fail 2 "FAILED_COMMAND_SHA_DIFFERS:$FAILED_COMMAND_OBSERVED_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$BIND_AUDIT" "$FAILED_COMMAND" \
  "$FAILED_RUN_LOG" "$FAILED_STARTED" "$FAILED_FINISHED" \
  "$OLD_WRAPPER" "$NEW_WRAPPER" "$FORMAL_RUNNER" \
  "$COMMAND_NEW" "$MANIFEST" \
  >"$REPORT" <<'PY'
from __future__ import annotations
import ast, hashlib, json, os, pathlib, re, shlex, sys

P=pathlib.Path(sys.argv[1]).resolve()
PYTHON=pathlib.Path(sys.argv[2]).resolve()
BIND_AUDIT=pathlib.Path(sys.argv[3]).resolve()
FAILED_COMMAND=pathlib.Path(sys.argv[4]).resolve()
FAILED_RUN_LOG=pathlib.Path(sys.argv[5]).resolve()
FAILED_STARTED=pathlib.Path(sys.argv[6]).resolve()
FAILED_FINISHED=pathlib.Path(sys.argv[7]).resolve()
OLD_WRAPPER=pathlib.Path(sys.argv[8]).resolve()
NEW_WRAPPER=pathlib.Path(sys.argv[9]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[10]).resolve()
COMMAND_NEW=pathlib.Path(sys.argv[11]).resolve()
MANIFEST=pathlib.Path(sys.argv[12]).resolve()

EXPECTED_OLD_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
FAILED_COMMAND_SHA="bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4"
FAIL_REASON="tree snapshot workplan/checkpoint binding differs"

def obj(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def shell_statements(raw):
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    out=[]
    for line in joined.splitlines():
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        out.append(shlex.split(stripped,comments=True,posix=True))
    return out

def parse_options(tokens,start):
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

binding=obj(BIND_AUDIT)
failed_finished=obj(FAILED_FINISHED)

if binding.get("classification") != \
   "HISTORICAL_TASK_AUTHORITY_VS_LATEST_SNAPSHOT_WORKPLAN_BINDING_MISMATCH_PROVEN":
    raise RuntimeError("binding root-cause classification differs")

for key in (
    "historical_authority_root_count_2",
    "primary_authority_root_count_8",
    "latest_snapshot_workplan_single_value",
    "latest_snapshots_bind_primary_workplan",
    "latest_snapshot_checkpoint_single_value",
    "historical_roots_task_authority_workplan_mismatch_exact",
    "binding_error_source_site_found",
    "wrapper_expected_restore_binding_rows_found",
    "wrapper_latest_snapshot_override_rows_found",
):
    if (binding.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"binding prerequisite false: {key}")

if sha(OLD_WRAPPER)!=EXPECTED_OLD_WRAPPER_SHA:
    raise RuntimeError("old wrapper SHA differs")
if sha(FAILED_COMMAND)!=FAILED_COMMAND_SHA:
    raise RuntimeError("failed command SHA differs")
if failed_finished.get("status")!="FAILED" or int(failed_finished.get("return_code",-1))!=1:
    raise RuntimeError("failed guard state differs")
if failed_finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")

fails=[]
for line in FAILED_RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines():
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fails.append(value)
if len(fails)!=1 or fails[0].get("reason")!=FAIL_REASON:
    raise RuntimeError("failed wrapper binding reason differs")

source=OLD_WRAPPER.read_text(encoding="utf-8",errors="ignore")
tree=ast.parse(source)
compile(tree,str(OLD_WRAPPER),"exec")
lines=source.splitlines(keepends=True)
offsets=[0]
for line in lines:
    offsets.append(offsets[-1]+len(line))

def seg(node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def start(lineno):
    return offsets[lineno-1]

main=next(
    (x for x in tree.body
     if isinstance(x,(ast.FunctionDef,ast.AsyncFunctionDef)) and x.name=="main"),
    None,
)
if main is None:
    raise RuntimeError("wrapper main missing")

document_assign=[]
restore_assign=[]
for node in ast.walk(main):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    names=[seg(t) for t in targets]
    if "document" in names and node.value is not None and "_r46_snapshot_docs_by_root.get" in seg(node.value):
        document_assign.append(node)
    if "tree" in names and isinstance(node.value,ast.Call):
        try:
            fn=ast.unparse(node.value.func)
        except Exception:
            fn=""
        if fn.split(".")[-1]=="restore_tree":
            restore_assign.append(node)

if len(document_assign)!=1:
    raise RuntimeError(f"document assignment count={len(document_assign)}")
if len(restore_assign)!=1:
    raise RuntimeError(f"restore assignment count={len(restore_assign)}")

doc_assign=document_assign[0]
restore=restore_assign[0]
if doc_assign.lineno>=restore.lineno:
    raise RuntimeError("document override is not before restore")

restore_call=restore.value
keywords={kw.arg:kw for kw in restore_call.keywords if kw.arg is not None}
if ast.unparse(keywords["expected_search_workplan_sha256"].value)!="expected_restore_workplan_sha256":
    raise RuntimeError("old restore workplan expression differs")
if ast.unparse(keywords["expected_checkpoint_sha256"].value)!="adapter.checkpoint_sha256":
    raise RuntimeError("old restore checkpoint expression differs")

# Insert latest-document bindings immediately before restore. The existing
# task-authority workplan assignment is intentionally left untouched; it is
# shadowed only after the actual latest snapshot document has been selected.
restore_indent=re.match(r"^(\s*)",lines[restore.lineno-1]).group(1)
binding_text=(
    f'{restore_indent}# Snapshot persistence authority is independent of task authority.\n'
    f'{restore_indent}expected_restore_workplan_sha256 = '
    'str(document["search_workplan_sha256"])\n'
    f'{restore_indent}expected_restore_checkpoint_sha256 = '
    'str(document["checkpoint_sha256"])\n'
)

patched=source[:start(restore.lineno)] + binding_text + source[start(restore.lineno):]

old_kw="expected_checkpoint_sha256=adapter.checkpoint_sha256"
new_kw="expected_checkpoint_sha256=expected_restore_checkpoint_sha256"
if patched.count(old_kw)!=1:
    raise RuntimeError(f"old checkpoint kw count={patched.count(old_kw)}")
patched=patched.replace(old_kw,new_kw,1)

patched_tree=ast.parse(patched)
compile(patched_tree,str(NEW_WRAPPER),"exec")
patched_main=next(
    (x for x in patched_tree.body
     if isinstance(x,(ast.FunctionDef,ast.AsyncFunctionDef)) and x.name=="main"),
    None,
)
if patched_main is None:
    raise RuntimeError("patched main missing")

assigns={}
restore_calls=[]
for node in ast.walk(patched_main):
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            try:
                name=ast.unparse(target)
            except Exception:
                continue
            assigns.setdefault(name,[]).append(node)
        if any(ast.unparse(t)=="tree" for t in targets) and isinstance(node.value,ast.Call):
            try:
                fn=ast.unparse(node.value.func)
            except Exception:
                fn=""
            if fn.split(".")[-1]=="restore_tree":
                restore_calls.append(node.value)

if len(assigns.get("expected_restore_workplan_sha256",[]))<2:
    raise RuntimeError("snapshot workplan override assignment missing")
if len(assigns.get("expected_restore_checkpoint_sha256",[]))!=1:
    raise RuntimeError("snapshot checkpoint override assignment missing")
if len(restore_calls)!=1:
    raise RuntimeError("patched restore call count differs")

final_workplan=assigns["expected_restore_workplan_sha256"][-1]
final_checkpoint=assigns["expected_restore_checkpoint_sha256"][0]
wp_expr=ast.unparse(final_workplan.value)
cp_expr=ast.unparse(final_checkpoint.value)
if "document['search_workplan_sha256']" not in wp_expr and 'document["search_workplan_sha256"]' not in wp_expr:
    raise RuntimeError("final workplan binding is not snapshot document")
if "document['checkpoint_sha256']" not in cp_expr and 'document["checkpoint_sha256"]' not in cp_expr:
    raise RuntimeError("final checkpoint binding is not snapshot document")

kw={x.arg:x for x in restore_calls[0].keywords if x.arg is not None}
if ast.unparse(kw["expected_search_workplan_sha256"].value)!="expected_restore_workplan_sha256":
    raise RuntimeError("patched restore workplan kw differs")
if ast.unparse(kw["expected_checkpoint_sha256"].value)!="expected_restore_checkpoint_sha256":
    raise RuntimeError("patched restore checkpoint kw differs")

for fragment in (
    "_resolve_task_authority(",
    "historical_root_ids",
    "task=task",
    "_r46_snapshot_docs_by_root.get(str(root_id))",
    "execute_resumable_search_wave(",
):
    if fragment not in patched:
        raise RuntimeError("patched wrapper lost contract: "+fragment)

tmp=NEW_WRAPPER.with_suffix(NEW_WRAPPER.suffix+".tmp")
tmp.write_text(patched,encoding="utf-8")
compile(ast.parse(tmp.read_text(encoding="utf-8")),str(tmp),"exec")
tmp.replace(NEW_WRAPPER)
NEW_WRAPPER.chmod(0o750)
new_wrapper_sha=sha(NEW_WRAPPER)

# Validate current real-root binding evidence under new semantics.
root_bindings=binding["root_bindings"]
if len(root_bindings)!=10:
    raise RuntimeError("binding report root count differs")
historical=set(binding["authority_historical_root_ids"])
if len(historical)!=2:
    raise RuntimeError("historical root count differs")
for root,row in root_bindings.items():
    if not isinstance(row["snapshot_search_workplan_sha256"],str):
        raise RuntimeError(f"snapshot workplan invalid: {root}")
    if not isinstance(row["snapshot_checkpoint_sha256"],str):
        raise RuntimeError(f"snapshot checkpoint invalid: {root}")

# New command: exact failed GPU3-env payload, wrapper path only changes.
raw=FAILED_COMMAND.read_text(encoding="utf-8",errors="ignore")
statements=shell_statements(raw)
exports=[x for x in statements if x and x[0]=="export"]
exec_rows=[x for x in statements if x and x[0]=="exec"]
if exports!=[["export","CUDA_VISIBLE_DEVICES=3"]]:
    raise RuntimeError(f"failed CUDA export differs: {exports}")
if len(exec_rows)!=1:
    raise RuntimeError("failed exec count differs")

old_tokens=exec_rows[0]
if pathlib.Path(old_tokens[1]).resolve()!=PYTHON:
    raise RuntimeError("failed Python differs")
if pathlib.Path(old_tokens[2]).resolve()!=OLD_WRAPPER:
    raise RuntimeError("failed wrapper differs")

new_tokens=list(old_tokens)
new_tokens[2]=str(NEW_WRAPPER)
rendered=" \\\n  ".join(shlex.quote(t) for t in new_tokens)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# GPU3 canary with latest-snapshot document restore binding.\n"
    "export CUDA_VISIBLE_DEVICES=3\n\n"
    +rendered+"\n"
)
COMMAND_NEW.write_text(command_text,encoding="utf-8")
COMMAND_NEW.chmod(0o750)
new_command_sha=sha(COMMAND_NEW)
if new_command_sha==FAILED_COMMAND_SHA:
    raise RuntimeError("new command fingerprint did not change")

guard=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/new_command_sha
if guard.exists():
    raise RuntimeError(f"new execution guard already exists: {guard}")

new_statements=shell_statements(command_text)
new_exports=[x for x in new_statements if x and x[0]=="export"]
new_exec=[x for x in new_statements if x and x[0]=="exec"]
if new_exports!=[["export","CUDA_VISIBLE_DEVICES=3"]]:
    raise RuntimeError("new CUDA export differs")
if len(new_exec)!=1:
    raise RuntimeError("new exec count differs")
if pathlib.Path(new_exec[0][1]).resolve()!=PYTHON:
    raise RuntimeError("new Python differs")
if pathlib.Path(new_exec[0][2]).resolve()!=NEW_WRAPPER:
    raise RuntimeError("new wrapper differs")
if new_exec[0][3:]!=old_tokens[3:]:
    raise RuntimeError("CLI payload changed beyond wrapper path")

options=parse_options(new_exec[0],3)
if options.get("--write") is not True:
    raise RuntimeError("new write flag absent")
if str(options.get("--physical-gpu-id"))!="3":
    raise RuntimeError("new physical GPU differs")
if str(options.get("--simulations-per-root"))!="1":
    raise RuntimeError("new simulation budget differs")

snapshot_manifest=pathlib.Path(options["--latest-snapshot-manifest"]).resolve()
if not snapshot_manifest.is_file():
    raise RuntimeError("latest snapshot manifest missing")

manifest={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r6-snapshot-binding-canary-freeze-v1",
    "freeze_only":True,
    "failed_fingerprint":{
        "command_sha256":FAILED_COMMAND_SHA,
        "guard_path":str(FAILED_STARTED.parent),
        "return_code":1,
        "failure_reason":FAIL_REASON,
        "rerun_permitted":False,
        "mcts_search_executed":False,
        "partial_real_artifact_present":False,
        "wave3_continuation_present":False,
    },
    "wrapper_revision":{
        "old_wrapper_path":str(OLD_WRAPPER),
        "old_wrapper_sha256":sha(OLD_WRAPPER),
        "new_wrapper_path":str(NEW_WRAPPER),
        "new_wrapper_sha256":new_wrapper_sha,
        "formal_runner_path":str(FORMAL_RUNNER),
        "formal_runner_sha256":sha(FORMAL_RUNNER),
        "formal_runner_modified":False,
        "task_authority_preserved":True,
        "restore_workplan_binding":"document.search_workplan_sha256",
        "restore_checkpoint_binding":"document.checkpoint_sha256",
        "historical_authority_root_count":2,
    },
    "new_command":{
        "path":str(COMMAND_NEW),
        "sha256":new_command_sha,
        "execution_guard_path":str(guard),
        "execution_guard_absent":True,
        "cuda_visible_devices":"3",
        "physical_gpu_id":3,
        "python_path":str(PYTHON),
        "wrapper_path":str(NEW_WRAPPER),
        "wrapper_sha256":new_wrapper_sha,
        "latest_snapshot_manifest_path":str(snapshot_manifest),
        "source_wave_index":2,
        "expected_wave_index":3,
        "root_count":10,
        "simulations_per_root":1,
        "total_simulations":10,
        "write_enabled":True,
        "cli_payload_identical_except_wrapper_path":True,
    },
    "safe_to_execute_new_fingerprint":True,
}
MANIFEST.write_text(json.dumps(manifest,indent=2,sort_keys=True),encoding="utf-8")

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r6-snapshot-binding-patch-freeze-v1",
    "audit_mode":"PATCH_CANARY_ONLY_WRAPPER_AND_FREEZE_NEW_FINGERPRINT_NO_GPU",
    "classification":
        "CANARY_WRAPPER_SNAPSHOT_DOCUMENT_BINDING_PATCHED_NEW_FINGERPRINT_FROZEN",
    "next_action":
        "R46_R14_R4_R3_R3_R6_R6_R7_EXECUTE_SNAPSHOT_BOUND_GPU3_CANARY_EXACTLY_ONCE",
    "checks":{
        "binding_root_cause_proven":True,
        "historical_authority_root_count_2":True,
        "task_authority_preserved":True,
        "old_wrapper_unchanged":sha(OLD_WRAPPER)==EXPECTED_OLD_WRAPPER_SHA,
        "formal_runner_unchanged":True,
        "new_wrapper_python_compile_passed":True,
        "new_restore_workplan_from_snapshot_document":True,
        "new_restore_checkpoint_from_snapshot_document":True,
        "new_restore_task_authority_still_independent":True,
        "failed_fingerprint_rerun_forbidden":True,
        "failed_search_not_executed":True,
        "new_cuda_visible_devices_exact_3":True,
        "new_physical_gpu_id_3":True,
        "new_cli_payload_identical_except_wrapper_path":True,
        "new_latest_snapshot_binding_exact":True,
        "new_simulations_per_root_1":True,
        "new_total_simulations_10":True,
        "new_write_enabled":True,
        "new_guard_absent":True,
        "cuda_hidden_for_patch_freeze":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "manifest":manifest,
    "source_modified":False,
    "formal_runner_modified":False,
    "canary_wrapper_created":True,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" -m py_compile "$NEW_WRAPPER"

FORMAL_RUNNER_SHA_AFTER="$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')"
[ "$FORMAL_RUNNER_SHA_AFTER" = "$FORMAL_RUNNER_SHA_BEFORE" ] \
  || fail 3 "FORMAL_RUNNER_CHANGED_UNEXPECTEDLY"

"$PYTHON" - "$REPORT" >"$OUT/details.txt" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
m=d["manifest"]; w=m["wrapper_revision"]; c=m["new_command"]
print("OLD_WRAPPER_SHA256="+w["old_wrapper_sha256"])
print("NEW_WRAPPER_SHA256="+w["new_wrapper_sha256"])
print("NEW_WRAPPER="+w["new_wrapper_path"])
print("FORMAL_RUNNER_SHA256="+w["formal_runner_sha256"])
print("TASK_AUTHORITY_PRESERVED="+str(bool(w["task_authority_preserved"])).lower())
print("RESTORE_WORKPLAN_BINDING="+w["restore_workplan_binding"])
print("RESTORE_CHECKPOINT_BINDING="+w["restore_checkpoint_binding"])
print("NEW_COMMAND_SHA256="+c["sha256"])
print("NEW_COMMAND="+c["path"])
print("NEW_EXECUTION_GUARD="+c["execution_guard_path"])
print("NEW_CUDA_VISIBLE_DEVICES="+c["cuda_visible_devices"])
print("NEW_PHYSICAL_GPU_ID="+str(c["physical_gpu_id"]))
print("NEW_SOURCE_WAVE_INDEX="+str(c["source_wave_index"]))
print("NEW_EXPECTED_WAVE_INDEX="+str(c["expected_wave_index"]))
print("NEW_ROOT_COUNT="+str(c["root_count"]))
print("NEW_SIMULATIONS_PER_ROOT="+str(c["simulations_per_root"]))
print("NEW_TOTAL_SIMULATIONS="+str(c["total_simulations"]))
print("NEW_WRITE_ENABLED="+str(bool(c["write_enabled"])).lower())
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R6_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=PATCH_CANARY_ONLY_WRAPPER_AND_FREEZE_NEW_FINGERPRINT_NO_GPU"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "CANARY_WRAPPER_CREATED=true"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "FAILED_FINGERPRINT_RERUN_PERMITTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |OLD_WRAPPER_SHA256|NEW_WRAPPER_SHA256|NEW_WRAPPER|FORMAL_RUNNER_SHA256|TASK_AUTHORITY_PRESERVED|RESTORE_WORKPLAN_BINDING|RESTORE_CHECKPOINT_BINDING|NEW_COMMAND_SHA256|NEW_COMMAND|NEW_EXECUTION_GUARD|NEW_CUDA_VISIBLE_DEVICES|NEW_PHYSICAL_GPU_ID|NEW_SOURCE_WAVE_INDEX|NEW_EXPECTED_WAVE_INDEX|NEW_ROOT_COUNT|NEW_SIMULATIONS_PER_ROOT|NEW_TOTAL_SIMULATIONS|NEW_WRITE_ENABLED)' \
    "$OUT/details.txt" || true
  echo "MANIFEST=$MANIFEST"
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
