#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R9"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_visit_authority_and_freeze_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r9_visit_authority_patch.json"
MANIFEST="$OUT/r46_r14_visit_authority_canary_manifest.json"
COMMAND_NEW="$OUT/r46_r14_visit_authority_gpu3_canary_command.sh"

OLD_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_binding_canary.py"
NEW_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

EXPECTED_OLD_WRAPPER_SHA="aaedae8625b0b91d2ff1a232788f6ab9f5f07f11474c972be612fe0a495dea7c"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
FAILED_COMMAND_SHA="2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739"
FAILED_GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$FAILED_COMMAND_SHA"

mkdir -p "$OUT"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

VISIT_AUDIT_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R8_R1_projectwide_visit_invariant_trace_*')"
FAILED_FREEZE_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R6_patch_snapshot_binding_and_freeze_*')"
FAILED_RUN_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7_execute_snapshot_bound_gpu3_canary_*')"

[ -n "$VISIT_AUDIT_DIR" ] && [ -d "$VISIT_AUDIT_DIR" ] || fail 2 "R8_R1_AUDIT_DIR_NOT_FOUND"
[ -n "$FAILED_FREEZE_DIR" ] && [ -d "$FAILED_FREEZE_DIR" ] || fail 2 "R6_R6_R6_FREEZE_DIR_NOT_FOUND"
[ -n "$FAILED_RUN_DIR" ] && [ -d "$FAILED_RUN_DIR" ] || fail 2 "R6_R6_R7_RUN_DIR_NOT_FOUND"

VISIT_AUDIT="$VISIT_AUDIT_DIR/r46_r14_r4_r3_r3_r6_r6_r8_r1_visit_invariant.json"
FAILED_COMMAND="$FAILED_FREEZE_DIR/r46_r14_snapshot_binding_gpu3_canary_command.sh"
FAILED_RUN_LOG="$FAILED_RUN_DIR/snapshot_bound_gpu3_canary.log"
FAILED_STARTED="$FAILED_GUARD/started.json"
FAILED_FINISHED="$FAILED_GUARD/finished.json"

for f in "$VISIT_AUDIT" "$FAILED_COMMAND" "$FAILED_RUN_LOG" "$FAILED_STARTED" \
         "$FAILED_FINISHED" "$OLD_WRAPPER" "$FORMAL_RUNNER" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ ! -e "$NEW_WRAPPER" ] || fail 2 "NEW_CANARY_WRAPPER_ALREADY_EXISTS:$NEW_WRAPPER"

[ "$(sha256sum "$OLD_WRAPPER" | awk '{print $1}')" = "$EXPECTED_OLD_WRAPPER_SHA" ] \
  || fail 2 "OLD_WRAPPER_SHA_DIFFERS"
FORMAL_RUNNER_SHA_BEFORE="$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')"
[ "$FORMAL_RUNNER_SHA_BEFORE" = "$EXPECTED_FORMAL_RUNNER_SHA" ] \
  || fail 2 "FORMAL_RUNNER_SHA_DIFFERS"
[ "$(sha256sum "$FAILED_COMMAND" | awk '{print $1}')" = "$FAILED_COMMAND_SHA" ] \
  || fail 2 "FAILED_COMMAND_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$VISIT_AUDIT" "$FAILED_COMMAND" \
  "$FAILED_RUN_LOG" "$FAILED_STARTED" "$FAILED_FINISHED" \
  "$OLD_WRAPPER" "$NEW_WRAPPER" "$FORMAL_RUNNER" "$COMMAND_NEW" "$MANIFEST" \
  >"$REPORT" <<'PY_PATCH'
from __future__ import annotations
import ast, hashlib, json, os, pathlib, re, shlex, sys

P=pathlib.Path(sys.argv[1]).resolve()
PYTHON=pathlib.Path(sys.argv[2]).resolve()
VISIT_AUDIT=pathlib.Path(sys.argv[3]).resolve()
FAILED_COMMAND=pathlib.Path(sys.argv[4]).resolve()
FAILED_RUN_LOG=pathlib.Path(sys.argv[5]).resolve()
FAILED_STARTED=pathlib.Path(sys.argv[6]).resolve()
FAILED_FINISHED=pathlib.Path(sys.argv[7]).resolve()
OLD_WRAPPER=pathlib.Path(sys.argv[8]).resolve()
NEW_WRAPPER=pathlib.Path(sys.argv[9]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[10]).resolve()
COMMAND_NEW=pathlib.Path(sys.argv[11]).resolve()
MANIFEST=pathlib.Path(sys.argv[12]).resolve()

EXPECTED_OLD_WRAPPER_SHA="aaedae8625b0b91d2ff1a232788f6ab9f5f07f11474c972be612fe0a495dea7c"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
FAILED_COMMAND_SHA="2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739"
FAIL_REASON="wave did not start from post-backup visits"

def load(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def shell_rows(raw):
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    rows=[]
    for line in joined.splitlines():
        s=line.strip()
        if not s or s.startswith("#") or s.startswith("#!"):
            continue
        rows.append(shlex.split(s,comments=True,posix=True))
    return rows

def parse_opts(tokens,start=0):
    out={}; i=start
    while i<len(tokens):
        t=tokens[i]
        if t.startswith("--"):
            if "=" in t:
                k,v=t.split("=",1); out[k]=v
            elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
                out[t]=tokens[i+1]; i+=1
            else:
                out[t]=True
        i+=1
    return out

audit=load(VISIT_AUDIT)
finished=load(FAILED_FINISHED)

if audit.get("classification")!="POST_SEARCH_VISIT_INVARIANT_FAILURE_BEFORE_PERSISTENCE_PROVEN":
    raise RuntimeError("R8_R1 classification differs")

for key in (
    "failed_command_sha_exact","failed_guard_rc_1","rerun_forbidden",
    "exact_fail_reason_confirmed","exact_reason_source_found_projectwide",
    "reason_function_symbol_found","wrapper_execute_call_exactly_one",
    "post_search_failure_proven","failure_before_persistence",
    "committed_visit_contract_present",
    "input_root_visit_counts_from_committed_present",
    "wave3_continuation_absent","source_snapshots_unchanged_all_10",
):
    if (audit.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R8_R1 prerequisite false: {key}")

partial=(audit.get("execution_window") or {}).get("partial_real_artifacts",[])
partial_count=int((audit.get("execution_window") or {}).get("partial_real_artifact_count",0))
if partial_count<=0:
    raise RuntimeError("R7 packing/cache side effects unexpectedly absent")
partial_roles=sorted(set(str(row.get("role")) for row in partial))
if any(role in ("MCTS_CONTINUATION","MCTS_SNAPSHOT_OR_ARTIFACT") for role in partial_roles):
    raise RuntimeError("tree/continuation partial persistence detected")

if sha(OLD_WRAPPER)!=EXPECTED_OLD_WRAPPER_SHA: raise RuntimeError("old wrapper SHA differs")
if sha(FORMAL_RUNNER)!=EXPECTED_FORMAL_RUNNER_SHA: raise RuntimeError("formal runner SHA differs")
if sha(FAILED_COMMAND)!=FAILED_COMMAND_SHA: raise RuntimeError("failed command SHA differs")
if finished.get("status")!="FAILED" or int(finished.get("return_code",-1))!=1:
    raise RuntimeError("failed guard state differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")

fails=[]
for line in FAILED_RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines():
    try: value=json.loads(line.strip())
    except Exception: continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fails.append(value)
if len(fails)!=1 or fails[0].get("reason")!=FAIL_REASON:
    raise RuntimeError("failed wrapper reason differs")

source=OLD_WRAPPER.read_text(encoding="utf-8",errors="ignore")

def locate(text):
    tree=ast.parse(text); compile(tree,"<wrapper>","exec")
    lines=text.splitlines(keepends=True)
    offs=[0]
    for line in lines: offs.append(offs[-1]+len(line))
    def start(n): return offs[n.lineno-1]
    def seg(n): return ast.get_source_segment(text,n) or ast.unparse(n)
    main=next(
        (n for n in tree.body if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef)) and n.name=="main"),
        None,
    )
    if main is None: raise RuntimeError("main missing")
    parent={}
    for p in ast.walk(main):
        for c in ast.iter_child_nodes(p): parent[c]=p
    restore=[]; execute=[]; audits=[]; cores=[]
    for n in ast.walk(main):
        if isinstance(n,(ast.Assign,ast.AnnAssign)):
            targets=n.targets if isinstance(n,ast.Assign) else [n.target]
            names=[ast.unparse(t) for t in targets]
            tx=seg(n)
            if "tree" in names and "restore_tree(" in tx: restore.append(n)
            if "result" in names and "execute_resumable_search_wave(" in tx: execute.append(n)
            if "core" in names and "input_root_visit_counts" in tx: cores.append(n)
        if isinstance(n,ast.Call):
            try: fn=ast.unparse(n.func).split(".")[-1]
            except Exception: fn=""
            if fn=="audit_wave_reuse": audits.append(n)
    if not (len(restore)==len(execute)==len(audits)==len(cores)==1):
        raise RuntimeError(
            f"cardinality restore={len(restore)} execute={len(execute)} "
            f"audit={len(audits)} core={len(cores)}"
        )
    cur=restore[0]; loop=None
    while cur in parent:
        cur=parent[cur]
        if isinstance(cur,(ast.For,ast.AsyncFor)):
            loop=cur; break
    if loop is None: raise RuntimeError("restore loop missing")
    return tree,lines,offs,start,seg,main,parent,restore[0],execute[0],audits[0],cores[0],loop

tree,lines,offs,start,seg,main,parent,restore,execute,audit_call,core,loop=locate(source)
akw={kw.arg:kw for kw in audit_call.keywords if kw.arg is not None}
if ast.unparse(akw["committed_snapshots"].value)!="committed":
    raise RuntimeError("legacy audit authority already differs")

legacy_core=re.compile(
    r'("input_root_visit_counts"\s*:\s*\{\s*'
    r'str\(row\["root_id"\]\)\s*:\s*int\(row\["root_visits"\]\)\s*'
    r'for\s+row\s+in\s+)committed(\s*\})', re.S,
)
if not legacy_core.search(seg(core)):
    raise RuntimeError("legacy continuation input visits pattern absent")

helper = '''
def _r46_snapshot_root_visits(document: dict[str, object]) -> int:
    nodes = document.get("nodes")
    if isinstance(nodes, dict):
        rows = [value for value in nodes.values() if isinstance(value, dict)]
    elif isinstance(nodes, list):
        rows = [value for value in nodes if isinstance(value, dict)]
    else:
        raise InterleavedWaveContinuationError(
            "latest snapshot nodes are unavailable for visit authority"
        )
    roots = [
        row for row in rows
        if row.get("parent_node_id") in (None, "", "None", "null")
    ]
    if len(roots) != 1:
        roots = [
            row for row in rows
            if isinstance(row.get("mutation_history"), list)
            and len(row["mutation_history"]) == 0
        ]
    if len(roots) != 1:
        raise InterleavedWaveContinuationError(
            "latest snapshot root node is not uniquely resolvable"
        )
    visits = roots[0].get("visits")
    if not isinstance(visits, int) or visits < 0:
        raise InterleavedWaveContinuationError(
            "latest snapshot root visits are invalid"
        )
    return visits


'''
patched=source[:start(main)]+helper+source[start(main):]

# initialize trusted start-visit map immediately before restore loop
_,lines,offs,start,seg,main,parent,restore,execute,audit_call,core,loop=locate(patched)
loop_indent=re.match(r"^(\s*)",lines[loop.lineno-1]).group(1)
patched=patched[:start(loop)] + (
    f"{loop_indent}restored_start_visit_counts: dict[str, int] = {{}}\n"
) + patched[start(loop):]

# record start visits from the actual immutable latest snapshot document
_,lines,offs,start,seg,main,parent,restore,execute,audit_call,core,loop=locate(patched)
restore_indent=re.match(r"^(\s*)",lines[restore.lineno-1]).group(1)
after_restore=offs[restore.end_lineno]
patched=patched[:after_restore] + (
    f'{restore_indent}restored_start_visit_counts[str(root_id)] = '
    '_r46_snapshot_root_visits(document)\n'
) + patched[after_restore:]

# build an authority-preserving copy of committed rows before search
_,lines,offs,start,seg,main,parent,restore,execute,audit_call,core,loop=locate(patched)
indent=re.match(r"^(\s*)",lines[execute.lineno-1]).group(1)
authority = (
    f'{indent}expected_start_root_ids = '
    '{str(row["root_id"]) for row in committed}\n'
    f'{indent}if set(restored_start_visit_counts) != expected_start_root_ids:\n'
    f'{indent}    raise InterleavedWaveContinuationError(\n'
    f'{indent}        "latest snapshot visit authority root inventory differs"\n'
    f'{indent}    )\n'
    f'{indent}wave_start_snapshots = tuple(\n'
    f'{indent}    {{**row, "root_visits": int(\n'
    f'{indent}        restored_start_visit_counts[str(row["root_id"])]\n'
    f'{indent}    )}}\n'
    f'{indent}    for row in committed\n'
    f'{indent})\n'
)
patched=patched[:start(execute)]+authority+patched[start(execute):]

if patched.count("committed_snapshots=committed")!=1:
    raise RuntimeError("legacy audit textual count differs")
patched=patched.replace(
    "committed_snapshots=committed",
    "committed_snapshots=wave_start_snapshots",
    1,
)
patched,count=legacy_core.subn(r'\1wave_start_snapshots\2',patched,count=1)
if count!=1:
    raise RuntimeError("continuation input visit authority patch failed")

# semantic verification
tree_p,lines_p,offs_p,start_p,seg_p,main_p,parent_p,restore_p,execute_p,audit_p,core_p,loop_p=locate(patched)
akw={kw.arg:kw for kw in audit_p.keywords if kw.arg is not None}
if ast.unparse(akw["committed_snapshots"].value)!="wave_start_snapshots":
    raise RuntimeError("patched audit authority differs")
core_text=seg_p(core_p)
if "for row in wave_start_snapshots" not in core_text:
    raise RuntimeError("patched continuation input authority differs")

for fragment in (
    "_r46_snapshot_root_visits(document)",
    "restored_start_visit_counts",
    "wave_start_snapshots",
    'str(document["search_workplan_sha256"])',
    'str(document["checkpoint_sha256"])',
    "_resolve_task_authority(",
    "execute_resumable_search_wave(",
):
    if fragment not in patched:
        raise RuntimeError("patched wrapper lost required contract: "+fragment)

tmp=NEW_WRAPPER.with_suffix(NEW_WRAPPER.suffix+".tmp")
tmp.write_text(patched,encoding="utf-8")
compile(ast.parse(tmp.read_text(encoding="utf-8")),str(tmp),"exec")
tmp.replace(NEW_WRAPPER)
NEW_WRAPPER.chmod(0o750)
new_wrapper_sha=sha(NEW_WRAPPER)

# new command differs only by wrapper path; CUDA/CLI remain frozen
rows=shell_rows(FAILED_COMMAND.read_text(encoding="utf-8",errors="ignore"))
exports=[r for r in rows if r and r[0]=="export"]
exec_rows=[r for r in rows if r and r[0]=="exec"]
if exports!=[["export","CUDA_VISIBLE_DEVICES=3"]] or len(exec_rows)!=1:
    raise RuntimeError("failed command shell contract differs")
old_tokens=exec_rows[0]
if pathlib.Path(old_tokens[1]).resolve()!=PYTHON:
    raise RuntimeError("failed Python differs")
if pathlib.Path(old_tokens[2]).resolve()!=OLD_WRAPPER:
    raise RuntimeError("failed wrapper differs")

new_tokens=list(old_tokens); new_tokens[2]=str(NEW_WRAPPER)
rendered=" \\\n  ".join(shlex.quote(t) for t in new_tokens)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# GPU3 canary with independent task, restore, and start-visit authority.\n"
    "export CUDA_VISIBLE_DEVICES=3\n\n"
    +rendered+"\n"
)
COMMAND_NEW.write_text(command_text,encoding="utf-8")
COMMAND_NEW.chmod(0o750)
new_command_sha=sha(COMMAND_NEW)
if new_command_sha==FAILED_COMMAND_SHA:
    raise RuntimeError("new fingerprint did not change")

guard=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/new_command_sha
if guard.exists():
    raise RuntimeError(f"new guard already exists: {guard}")

new_rows=shell_rows(command_text)
new_exports=[r for r in new_rows if r and r[0]=="export"]
new_exec=[r for r in new_rows if r and r[0]=="exec"]
if new_exports!=[["export","CUDA_VISIBLE_DEVICES=3"]] or len(new_exec)!=1:
    raise RuntimeError("new shell contract differs")
if pathlib.Path(new_exec[0][1]).resolve()!=PYTHON:
    raise RuntimeError("new Python differs")
if pathlib.Path(new_exec[0][2]).resolve()!=NEW_WRAPPER:
    raise RuntimeError("new wrapper differs")
if new_exec[0][3:]!=old_tokens[3:]:
    raise RuntimeError("CLI payload changed beyond wrapper path")

opts=parse_opts(new_exec[0],3)
if str(opts.get("--physical-gpu-id"))!="3": raise RuntimeError("physical GPU differs")
if str(opts.get("--simulations-per-root"))!="1": raise RuntimeError("simulations/root differs")
if opts.get("--write") is not True: raise RuntimeError("write flag absent")
snapshot_manifest=pathlib.Path(opts["--latest-snapshot-manifest"]).resolve()
if not snapshot_manifest.is_file(): raise RuntimeError("latest snapshot manifest missing")

root_cmp=audit.get("root_visit_comparison") or {}
if len(root_cmp)!=10: raise RuntimeError("R8 visit inventory differs")
latest_start_visits={
    root:int(row["latest_snapshot_start_visits"])
    for root,row in root_cmp.items()
}

manifest={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r9-visit-authority-canary-freeze-v1",
    "freeze_only":True,
    "failed_fingerprint":{
        "command_sha256":FAILED_COMMAND_SHA,
        "guard_path":str(FAILED_STARTED.parent),
        "return_code":1,
        "failure_reason":FAIL_REASON,
        "rerun_permitted":False,
        "mcts_search_executed_in_memory":True,
        "wave3_continuation_present":False,
        "partial_cache_artifact_count":partial_count,
        "partial_cache_roles":partial_roles,
        "packing_evidence_cache_reuse_permitted":True,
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
        "start_visit_authority":"latest_snapshot_document.root_node.visits",
        "audit_wave_reuse_input_authority":"wave_start_snapshots",
        "continuation_input_root_visit_authority":"wave_start_snapshots",
        "latest_start_visits_by_root":latest_start_visits,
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
    "contract":"r46-r14-r4-r3-r3-r6-r6-r9-visit-authority-patch-freeze-v1",
    "audit_mode":"PATCH_CANARY_ONLY_VISIT_AUTHORITY_AND_FREEZE_NO_GPU",
    "classification":"CANARY_VISIT_START_AUTHORITY_PATCHED_TO_LATEST_SNAPSHOT_NEW_FINGERPRINT_FROZEN",
    "next_action":"R46_R14_R4_R3_R3_R6_R6_R10_EXECUTE_VISIT_AUTHORITY_GPU3_CANARY_EXACTLY_ONCE",
    "checks":{
        "post_search_failure_before_persistence_proven":True,
        "failed_search_executed_in_memory":True,
        "failed_wave3_continuation_absent":True,
        "failed_source_snapshots_unchanged":True,
        "packing_evidence_cache_side_effects_preserved":partial_count>0,
        "packing_evidence_cache_reuse_permitted":True,
        "old_wrapper_unchanged":sha(OLD_WRAPPER)==EXPECTED_OLD_WRAPPER_SHA,
        "formal_runner_unchanged":sha(FORMAL_RUNNER)==EXPECTED_FORMAL_RUNNER_SHA,
        "new_wrapper_python_compile_passed":True,
        "task_authority_preserved":True,
        "snapshot_restore_authority_preserved":True,
        "new_start_visit_authority_from_snapshot_document":True,
        "new_audit_wave_reuse_uses_wave_start_snapshots":True,
        "new_continuation_input_visits_use_wave_start_snapshots":True,
        "failed_fingerprint_rerun_forbidden":True,
        "new_cuda_visible_devices_exact_3":True,
        "new_physical_gpu_id_3":True,
        "new_cli_payload_identical_except_wrapper_path":True,
        "new_latest_snapshot_binding_exact":True,
        "new_simulations_per_root_1":True,
        "new_total_simulations_10":True,
        "new_write_enabled":True,
        "new_guard_absent":True,
        "cuda_hidden_for_patch_freeze":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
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
PY_PATCH

"$PYTHON" -m py_compile "$NEW_WRAPPER"

FORMAL_RUNNER_SHA_AFTER="$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')"
[ "$FORMAL_RUNNER_SHA_AFTER" = "$FORMAL_RUNNER_SHA_BEFORE" ] \
  || fail 3 "FORMAL_RUNNER_CHANGED_UNEXPECTEDLY"

"$PYTHON" - "$REPORT" >"$OUT/details.txt" <<'PY_SUMMARY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
m=d["manifest"]; f=m["failed_fingerprint"]; w=m["wrapper_revision"]; c=m["new_command"]
print("FAILED_COMMAND_SHA256="+f["command_sha256"])
print("FAILED_RERUN_PERMITTED="+str(bool(f["rerun_permitted"])).lower())
print("FAILED_MCTS_SEARCH_EXECUTED_IN_MEMORY="+str(bool(f["mcts_search_executed_in_memory"])).lower())
print("FAILED_WAVE3_CONTINUATION_PRESENT="+str(bool(f["wave3_continuation_present"])).lower())
print("FAILED_PARTIAL_CACHE_ARTIFACT_COUNT="+str(f["partial_cache_artifact_count"]))
print("FAILED_PARTIAL_CACHE_ROLES="+json.dumps(f["partial_cache_roles"]))
print("OLD_WRAPPER_SHA256="+w["old_wrapper_sha256"])
print("NEW_WRAPPER_SHA256="+w["new_wrapper_sha256"])
print("NEW_WRAPPER="+w["new_wrapper_path"])
print("FORMAL_RUNNER_SHA256="+w["formal_runner_sha256"])
print("START_VISIT_AUTHORITY="+w["start_visit_authority"])
print("AUDIT_WAVE_REUSE_INPUT_AUTHORITY="+w["audit_wave_reuse_input_authority"])
print("CONTINUATION_INPUT_ROOT_VISIT_AUTHORITY="+w["continuation_input_root_visit_authority"])
print("LATEST_START_VISITS_BY_ROOT="+json.dumps(w["latest_start_visits_by_root"],sort_keys=True))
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
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R9_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=PATCH_CANARY_ONLY_VISIT_AUTHORITY_AND_FREEZE_NO_GPU"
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
'^(NEXT_ACTION|CHECK |FAILED_COMMAND_SHA256|FAILED_RERUN_PERMITTED|FAILED_MCTS_SEARCH_EXECUTED_IN_MEMORY|FAILED_WAVE3_CONTINUATION_PRESENT|FAILED_PARTIAL_CACHE_ARTIFACT_COUNT|FAILED_PARTIAL_CACHE_ROLES|OLD_WRAPPER_SHA256|NEW_WRAPPER_SHA256|NEW_WRAPPER|FORMAL_RUNNER_SHA256|START_VISIT_AUTHORITY|AUDIT_WAVE_REUSE_INPUT_AUTHORITY|CONTINUATION_INPUT_ROOT_VISIT_AUTHORITY|LATEST_START_VISITS_BY_ROOT|NEW_COMMAND_SHA256|NEW_COMMAND|NEW_EXECUTION_GUARD|NEW_CUDA_VISIBLE_DEVICES|NEW_PHYSICAL_GPU_ID|NEW_SOURCE_WAVE_INDEX|NEW_EXPECTED_WAVE_INDEX|NEW_ROOT_COUNT|NEW_SIMULATIONS_PER_ROOT|NEW_TOTAL_SIMULATIONS|NEW_WRITE_ENABLED)' \
    "$OUT/details.txt" || true
  echo "MANIFEST=$MANIFEST"
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
