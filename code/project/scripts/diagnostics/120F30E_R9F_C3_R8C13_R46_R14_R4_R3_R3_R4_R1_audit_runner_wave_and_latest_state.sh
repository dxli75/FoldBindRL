#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_runner_internal_wave_and_state_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r4_r1_runner_state_audit.json"
COMMAND="$OUT/r46_r14_small_gpu3_canary_command.sh"
MANIFEST="$OUT/r46_r14_small_gpu3_canary_manifest.json"

PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
PATCH_TEST="$PROJECT/tests/unit/mcts/test_childless_expanded_retry_contract.py"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

EXPECTED_SOURCE_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_TEST_SHA="05edee3c4f5793329e48690ad45480e07f036fefb908fe8e3b6cc09940236f86"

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

LATEST_POSTPATCH="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R3_post_patch_regression_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"

for pair in \
  "POSTPATCH:$LATEST_POSTPATCH" \
  "RUNTIME:$LATEST_RUNTIME" \
  "PERSIST:$LATEST_PERSIST"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_RUN_DIR_NOT_FOUND"
done

POSTPATCH_REPORT="$LATEST_POSTPATCH/r46_r14_r4_r3_r3_r3_post_patch_regression.json"
OLD_COMMAND="$LATEST_RUNTIME/r46_r14_frozen_execution_command.sh"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

for f in "$PATCHED_SOURCE" "$PATCH_TEST" "$RUNNER" \
         "$POSTPATCH_REPORT" "$OLD_COMMAND" "$PERSIST_REPORT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

SOURCE_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"
TEST_SHA="$(sha256sum "$PATCH_TEST" | awk '{print $1}')"

[ "$SOURCE_SHA" = "$EXPECTED_SOURCE_SHA" ] \
  || fail 2 "PATCHED_SOURCE_SHA_DIFFERS:$SOURCE_SHA"
[ "$TEST_SHA" = "$EXPECTED_TEST_SHA" ] \
  || fail 2 "PATCH_TEST_SHA_DIFFERS:$TEST_SHA"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$POSTPATCH_REPORT" "$OLD_COMMAND" "$PERSIST_REPORT" \
  "$RUNNER" "$COMMAND" "$MANIFEST" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
POSTPATCH_REPORT=pathlib.Path(sys.argv[2]).resolve()
OLD_COMMAND=pathlib.Path(sys.argv[3]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[4]).resolve()
RUNNER=pathlib.Path(sys.argv[5]).resolve()
COMMAND=pathlib.Path(sys.argv[6]).resolve()
MANIFEST=pathlib.Path(sys.argv[7]).resolve()

HEX64=re.compile(r"^[0-9a-f]{64}$")

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def seg(source,node):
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

def call_name(node):
    if not isinstance(node,ast.Call):
        return ""
    try:
        return ast.unparse(node.func)
    except Exception:
        return ""

def parse_command(path:pathlib.Path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    merged=re.sub(r"\\\s*\n"," ",text)
    tokens=shlex.split(merged,comments=True,posix=True)
    if not tokens:
        raise RuntimeError("old frozen command is empty")
    return text,tokens

def option_positions(tokens):
    out={}
    i=0
    while i<len(tokens):
        token=tokens[i]
        if token.startswith("--"):
            if "=" in token:
                key,value=token.split("=",1)
                out.setdefault(key,[]).append({
                    "index":i,"mode":"EQUALS","value":value
                })
            elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
                out.setdefault(token,[]).append({
                    "index":i,"mode":"PAIR","value":tokens[i+1]
                })
                i+=1
            else:
                out.setdefault(token,[]).append({
                    "index":i,"mode":"FLAG","value":True
                })
        i+=1
    return out

def option_value(mapping,key):
    rows=mapping.get(key) or []
    return None if len(rows)!=1 else rows[0]["value"]

def replace_option(tokens,key,value):
    mapping=option_positions(tokens)
    rows=mapping.get(key) or []
    if len(rows)!=1:
        raise RuntimeError(f"option {key} occurrence count={len(rows)}")
    row=rows[0]
    idx=row["index"]
    if row["mode"]=="PAIR":
        tokens[idx+1]=str(value)
    elif row["mode"]=="EQUALS":
        tokens[idx]=f"{key}={value}"
    else:
        raise RuntimeError(f"option {key} has no value")
    return tokens

def runner_options(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    options=[]
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        try:
            name=ast.unparse(node.func)
        except Exception:
            continue
        if not name.endswith("add_argument"):
            continue
        flags=[
            arg.value for arg in node.args
            if isinstance(arg,ast.Constant)
            and isinstance(arg.value,str)
            and arg.value.startswith("--")
        ]
        if flags:
            options.append({
                "flags":flags,
                "line":node.lineno,
                "call":seg(source,node),
            })
    return options

def wave_assignments(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    pmap=parent_map(tree)
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            text=seg(source,target)
            if "wave" not in text.lower():
                continue
            value=None if node.value is None else seg(source,node.value)
            fn=enclosing_function(node,pmap)
            rows.append({
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "target":text,
                "value":value,
                "statement":seg(source,node),
            })
    return rows

def restore_calls(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    pmap=parent_map(tree)
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        if call_name(node).split(".")[-1]!="restore_tree":
            continue
        fn=enclosing_function(node,pmap)
        rows.append({
            "line":node.lineno,
            "function":None if fn is None else fn.name,
            "args":[seg(source,arg) for arg in node.args],
            "keywords":{
                kw.arg:seg(source,kw.value)
                for kw in node.keywords if kw.arg is not None
            },
            "call":seg(source,node),
        })
    return rows

def assignments_for_names(path:pathlib.Path,needles):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    pmap=parent_map(tree)
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            target_text=seg(source,target)
            combined=target_text+" "+(
                "" if node.value is None else seg(source,node.value)
            )
            if not any(needle.lower() in combined.lower() for needle in needles):
                continue
            fn=enclosing_function(node,pmap)
            rows.append({
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "target":target_text,
                "value":None if node.value is None else seg(source,node.value),
                "statement":seg(source,node),
            })
    return rows

def latest_snapshot_inventory(persist):
    latest=persist.get("latest_snapshot_by_root") or {}
    if len(latest)!=10:
        raise RuntimeError(
            f"latest persisted snapshot root count={len(latest)}"
        )
    out={}
    waves=set()
    for root,row in sorted(latest.items()):
        if not isinstance(row,dict) or not isinstance(row.get("path"),str):
            raise RuntimeError(f"snapshot path missing for root {root}")
        path=pathlib.Path(row["path"]).resolve()
        document=obj(path)
        wave=int(document["wave_index"])
        waves.add(wave)
        out[root]={
            "path":str(path),
            "sha256":sha(path),
            "wave_index":wave,
            "snapshot_fingerprint":document.get("snapshot_fingerprint"),
            "search_workplan_sha256":document.get("search_workplan_sha256"),
            "checkpoint_sha256":document.get("checkpoint_sha256"),
        }
    if len(waves)!=1:
        raise RuntimeError(
            "latest persisted wave indexes differ: "
            +json.dumps(sorted(waves))
        )
    return out,next(iter(waves))

def find_json_paths_in_command(tokens):
    rows=[]
    for token in tokens:
        if not isinstance(token,str):
            continue
        if not token.startswith("/"):
            continue
        path=pathlib.Path(token)
        if path.exists() and path.is_file() and path.suffix==".json":
            rows.append(path.resolve())
    return sorted(set(rows))

def recursive_snapshot_refs(value:Any,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            low=key.lower()
            if isinstance(child,str):
                if HEX64.match(child) and "snapshot" in low:
                    rows.append({
                        "path":p,
                        "kind":"SHA",
                        "value":child,
                    })
                elif child.startswith("/") and "snapshot" in low:
                    candidate=pathlib.Path(child)
                    rows.append({
                        "path":p,
                        "kind":"PATH",
                        "value":child,
                        "exists":candidate.exists(),
                    })
            if isinstance(child,(dict,list)):
                rows.extend(recursive_snapshot_refs(child,p))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            p=f"{path}[{idx}]"
            if isinstance(child,(dict,list)):
                rows.extend(recursive_snapshot_refs(child,p))
    return rows

def snapshot_refs_from_command_artifacts(paths):
    rows=[]
    for path in paths:
        try:
            document=obj(path)
        except Exception:
            continue
        refs=recursive_snapshot_refs(document)
        if refs:
            rows.append({
                "artifact_path":str(path),
                "artifact_sha256":sha(path),
                "refs":refs,
            })
    return rows

def set_from_refs(rows):
    values=set()
    for artifact in rows:
        for ref in artifact["refs"]:
            if ref["kind"]=="SHA":
                values.add(ref["value"])
            elif ref["kind"]=="PATH" and ref.get("exists"):
                path=pathlib.Path(ref["value"]).resolve()
                if path.is_file():
                    values.add(sha(path))
    return values

postpatch=obj(POSTPATCH_REPORT)
persist=obj(PERSIST_REPORT)

if postpatch.get("classification") != \
   "PATCH_VERIFIED_ON_ALL_10_PERSISTED_ROOTS_DEAD_REOPEN_WORKING_UNTOUCHED":
    raise RuntimeError("post-patch regression classification differs")

for key in (
    "dead_roots_reopened_exact_4",
    "dead_roots_encoder_non_none",
    "dead_roots_effective_positive",
    "dead_roots_second_retry_blocked_same_wave",
    "working_roots_untouched_exact_6",
    "mcts_evidence_preserved_all_10",
    "persistent_provider_cache_unchanged",
):
    if (postpatch.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"post-patch preflight false: {key}")

old_text,tokens=parse_command(OLD_COMMAND)
positions=option_positions(tokens)
options=runner_options(RUNNER)
wave_rows=wave_assignments(RUNNER)
restore_rows=restore_calls(RUNNER)
state_rows=assignments_for_names(
    RUNNER,
    (
        "snapshot",
        "continuation",
        "commit",
        "restore",
        "wave_index",
    ),
)

latest_snapshots,latest_wave=latest_snapshot_inventory(persist)
latest_snapshot_shas={
    row["sha256"] for row in latest_snapshots.values()
}

json_paths=find_json_paths_in_command(tokens)
command_artifact_snapshot_refs=snapshot_refs_from_command_artifacts(
    json_paths
)
command_bound_snapshot_shas=set_from_refs(
    command_artifact_snapshot_refs
)

# Wave proof: accept only an explicit +1 derivation from a wave-like source.
wave_increment_rows=[]
for row in wave_rows:
    value=str(row.get("value") or "")
    normalized=re.sub(r"\s+"," ",value)
    if (
        "+ 1" in normalized
        or "+1" in normalized
    ) and "wave" in normalized.lower():
        wave_increment_rows.append(row)

internal_next_wave_proven=(len(wave_increment_rows)>=1)

# State proof is deliberately strict. Exact equality is strongest evidence.
state_binding_exact=(
    len(command_bound_snapshot_shas)==10
    and command_bound_snapshot_shas==latest_snapshot_shas
)

# Secondary proof: runner source explicitly consumes a latest-snapshot map.
runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
latest_map_markers=(
    "latest_snapshot_by_root",
    "latest_snapshot",
    "snapshot_by_root",
)
runner_internal_latest_marker=any(
    marker in runner_source
    for marker in latest_map_markers
)

# We do NOT accept a vague marker alone as exact binding, but report it.
state_binding_proven=state_binding_exact

simulation_key=next(
    (
        key for key in (
            "--simulations-per-root",
            "--simulations_per_root",
        )
        if key in positions
    ),
    None,
)
if simulation_key is None:
    raise RuntimeError("simulations-per-root option missing from old command")

gpu_key=next(
    (
        key for key in (
            "--physical-gpu-id",
            "--physical_gpu_id",
            "--gpu-id",
        )
        if key in positions
    ),
    None,
)
if gpu_key is None:
    raise RuntimeError("physical GPU option missing from old command")
physical_gpu=str(option_value(positions,gpu_key))
if physical_gpu!="3":
    raise RuntimeError(f"physical GPU differs: {physical_gpu}")

command_tokens=list(tokens)
command_tokens=replace_option(
    command_tokens,
    simulation_key,
    "1",
)

new_positions=option_positions(command_tokens)
changed_options={}
for key in sorted(set(positions)|set(new_positions)):
    before=option_value(positions,key)
    after=option_value(new_positions,key)
    if before!=after:
        changed_options[key]={"before":before,"after":after}

only_simulation_changed=(
    set(changed_options)=={simulation_key}
    and str(changed_options[simulation_key]["after"])=="1"
)

safe_to_freeze=(
    internal_next_wave_proven
    and state_binding_proven
    and only_simulation_changed
)

rendered=" \\\n  ".join(
    shlex.quote(token) for token in command_tokens
)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# Small GPU3 continuation canary: exactly 1 simulation per root.\n"
    "# Runner-internal next-wave logic and exact latest-state binding were\n"
    "# independently audited before this file was emitted.\n"
    +rendered
    +"\n"
)
command_sha=hashlib.sha256(
    command_text.encode("utf-8")
).hexdigest()

guard_dir=(
    P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/command_sha
)
guard_exists=guard_dir.exists()

manifest={
    "contract":"r46-r14-r4-r3-r3-r4-r1-runner-internal-wave-state-audit-v1",
    "freeze_only":True,
    "safe_to_execute":(
        safe_to_freeze and not guard_exists
    ),
    "latest_persisted_wave_index":latest_wave,
    "expected_canary_wave_index":latest_wave+1,
    "root_count":10,
    "simulations_per_root":1,
    "total_simulations":10,
    "physical_gpu_id":3,
    "internal_next_wave_proven":internal_next_wave_proven,
    "wave_increment_rows":wave_increment_rows,
    "latest_snapshot_inventory":latest_snapshots,
    "latest_snapshot_sha256_set":
        sorted(latest_snapshot_shas),
    "command_bound_snapshot_sha256_set":
        sorted(command_bound_snapshot_shas),
    "state_binding_exact":state_binding_exact,
    "runner_internal_latest_marker":
        runner_internal_latest_marker,
    "command_artifact_snapshot_refs":
        command_artifact_snapshot_refs,
    "changed_options":changed_options,
    "only_simulations_per_root_changed":
        only_simulation_changed,
    "command_sha256":command_sha,
    "execution_guard_path":str(guard_dir),
    "execution_guard_exists":guard_exists,
}
MANIFEST.write_text(
    json.dumps(manifest,indent=2,sort_keys=True),
    encoding="utf-8",
)

if safe_to_freeze and not guard_exists:
    COMMAND.write_text(command_text,encoding="utf-8")
    COMMAND.chmod(0o750)

if not internal_next_wave_proven:
    classification=(
        "RUNNER_INTERNAL_NEXT_WAVE_DERIVATION_NOT_PROVEN_FREEZE_BLOCKED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R4_R2_TRACE_RUNNER_WAVE_DERIVATION"
    )
elif not state_binding_proven:
    classification=(
        "RUNNER_OLD_COMMAND_NOT_BOUND_TO_LATEST_10_SNAPSHOTS_FREEZE_BLOCKED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R4_R2_BUILD_LATEST_SNAPSHOT_CANARY_WRAPPER"
    )
elif not only_simulation_changed:
    classification=(
        "CANARY_COMMAND_DIFF_EXCEEDS_SIMULATION_BUDGET_FREEZE_BLOCKED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R4_R2_REPAIR_CANARY_COMMAND_DIFF"
    )
elif guard_exists:
    classification=(
        "CANARY_EXECUTION_FINGERPRINT_ALREADY_GUARDED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R4_R2_AUDIT_EXISTING_EXECUTION_GUARD"
    )
else:
    classification=(
        "RUNNER_INTERNAL_NEXT_WAVE_AND_LATEST_STATE_BINDING_PROVEN_"
        "SMALL_GPU3_CANARY_FROZEN"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R5_EXECUTE_SMALL_GPU3_CANARY_EXACTLY_ONCE"
    )

report={
    "contract":"r46-r14-r4-r3-r3-r4-r1-runner-wave-state-audit-v1",
    "audit_mode":"READ_ONLY_RUNNER_INTERNAL_WAVE_AND_STATE_BINDING_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "post_patch_regression_passed":True,
        "runner_has_no_explicit_wave_option":
            not any(
                flag in {
                    "--wave-index","--wave_index"
                }
                for row in options for flag in row["flags"]
            ),
        "internal_next_wave_proven":
            internal_next_wave_proven,
        "latest_persisted_snapshot_count_10":
            len(latest_snapshots)==10,
        "latest_persisted_single_wave":True,
        "command_bound_snapshot_count_10":
            len(command_bound_snapshot_shas)==10,
        "command_bound_snapshots_equal_latest":
            state_binding_exact,
        "only_simulations_per_root_changed":
            only_simulation_changed,
        "physical_gpu3_preserved":
            physical_gpu=="3",
        "execution_guard_absent":
            not guard_exists,
    },
    "runner_options":options,
    "wave_assignments":wave_rows,
    "wave_increment_rows":wave_increment_rows,
    "restore_calls":restore_rows,
    "state_related_assignments":state_rows,
    "manifest":manifest,
    "command_path":(
        str(COMMAND)
        if safe_to_freeze and not guard_exists
        else None
    ),
    "command_sha256":(
        command_sha
        if safe_to_freeze
        else None
    ),
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("AUDIT_MODE="+d["audit_mode"])
print("SOURCE_MODIFIED=false")
print("PRODUCTION_CACHE_MODIFIED=false")
print("GPU_USED=false")
print("SEARCH_EXECUTED=false")
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
m=d["manifest"]
print(
    "LATEST_PERSISTED_WAVE_INDEX="
    +str(m["latest_persisted_wave_index"])
)
print(
    "EXPECTED_CANARY_WAVE_INDEX="
    +str(m["expected_canary_wave_index"])
)
print(
    "COMMAND_BOUND_SNAPSHOT_COUNT="
    +str(len(m["command_bound_snapshot_sha256_set"]))
)
print(
    "LATEST_SNAPSHOT_COUNT="
    +str(len(m["latest_snapshot_sha256_set"]))
)
print(
    "STATE_BINDING_EXACT="
    +str(bool(m["state_binding_exact"])).lower()
)
print(
    "RUNNER_INTERNAL_LATEST_MARKER="
    +str(bool(m["runner_internal_latest_marker"])).lower()
)
print(
    "CHANGED_OPTIONS="
    +json.dumps(m["changed_options"],sort_keys=True)
)
print("COMMAND_SHA256="+str(d["command_sha256"]))
print("COMMAND="+str(d["command_path"]))
for row in d["wave_increment_rows"][:20]:
    print(
        "WAVE_INCREMENT "
        f"line={row['line']} function={row['function']} "
        f"target={row['target']} "
        f"value={str(row['value']).replace(chr(10),' ')[:2400]}"
    )
for row in d["restore_calls"][:12]:
    print(
        "RESTORE_CALL "
        f"line={row['line']} function={row['function']} "
        f"args={json.dumps(row['args'])} "
        f"keywords={json.dumps(row['keywords'],sort_keys=True)}"
    )
PY

echo "MANIFEST=$MANIFEST"
echo "REPORT=$REPORT"
echo "REPORT_DIR=$OUT"
