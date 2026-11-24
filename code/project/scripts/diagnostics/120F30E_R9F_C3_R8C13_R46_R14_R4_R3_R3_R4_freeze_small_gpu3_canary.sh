#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_freeze_small_gpu3_canary_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r4_canary_freeze.json"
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

LATEST_CONTINUATION_SHA="3a0d64896e54f0b4d6362b01139d6dbf9c27f72b1c20f160ae024fdd3643ef15"
LATEST_CONTINUATION=P/"cache"/"interleaved_mcts_continuations"/f"{LATEST_CONTINUATION_SHA}.json"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_shell_command(path:pathlib.Path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    merged=re.sub(r"\\\s*\n"," ",text)
    tokens=shlex.split(merged,comments=True,posix=True)
    if not tokens:
        raise RuntimeError("old frozen command is empty")
    return text,tokens

def option_positions(tokens):
    out={}
    idx=0
    while idx<len(tokens):
        token=tokens[idx]
        if token.startswith("--"):
            if "=" in token:
                key,value=token.split("=",1)
                out.setdefault(key,[]).append({
                    "index":idx,
                    "mode":"EQUALS",
                    "value":value,
                })
            elif idx+1<len(tokens) and not tokens[idx+1].startswith("--"):
                out.setdefault(token,[]).append({
                    "index":idx,
                    "mode":"PAIR",
                    "value":tokens[idx+1],
                })
                idx+=1
            else:
                out.setdefault(token,[]).append({
                    "index":idx,
                    "mode":"FLAG",
                    "value":True,
                })
        idx+=1
    return out

def replace_option(tokens,key,value):
    positions=option_positions(tokens).get(key) or []
    if len(positions)!=1:
        raise RuntimeError(
            f"option {key} occurrence count={len(positions)}"
        )
    row=positions[0]
    idx=row["index"]
    if row["mode"]=="EQUALS":
        tokens[idx]=f"{key}={value}"
    elif row["mode"]=="PAIR":
        tokens[idx+1]=str(value)
    else:
        raise RuntimeError(f"option {key} is a flag, expected value")
    return tokens

def add_or_replace(tokens,key,value):
    positions=option_positions(tokens).get(key) or []
    if not positions:
        tokens.extend([key,str(value)])
        return tokens
    return replace_option(tokens,key,value)

def runner_options(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    options=set()
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        try:
            name=ast.unparse(node.func)
        except Exception:
            continue
        if not name.endswith("add_argument"):
            continue
        for arg in node.args:
            if isinstance(arg,ast.Constant) and isinstance(arg.value,str):
                if arg.value.startswith("--"):
                    options.add(arg.value)
    return sorted(options)

def find_latest_wave(persist:dict):
    latest=persist.get("latest_snapshot_by_root") or {}
    waves=[]
    paths=[]
    for root,row in latest.items():
        if not isinstance(row,dict) or not isinstance(row.get("path"),str):
            raise RuntimeError(f"latest snapshot path missing for root {root}")
        path=pathlib.Path(row["path"]).resolve()
        doc=obj(path)
        try:
            wave=int(doc["wave_index"])
        except Exception as exc:
            raise RuntimeError(
                f"snapshot wave_index invalid for {root}: {path}"
            ) from exc
        waves.append(wave)
        paths.append(str(path))
    if len(waves)!=10:
        raise RuntimeError(f"latest snapshot root count={len(waves)}")
    if len(set(waves))!=1:
        raise RuntimeError(
            "latest snapshot wave indexes differ: "
            +json.dumps(sorted(set(waves)))
        )
    return waves[0],paths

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
        raise RuntimeError(f"post-patch canary preflight false: {key}")

if not LATEST_CONTINUATION.is_file() or sha(LATEST_CONTINUATION)!=LATEST_CONTINUATION_SHA:
    raise RuntimeError("latest real continuation artifact missing or changed")

latest_wave,latest_snapshot_paths=find_latest_wave(persist)
canary_wave=latest_wave+1

old_text,tokens=parse_shell_command(OLD_COMMAND)
options=runner_options(RUNNER)
positions=option_positions(tokens)

# Core canary controls must already exist in the known-good command.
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
    raise RuntimeError("simulations-per-root option not found in old command")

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
    raise RuntimeError("physical GPU option not found in old command")
gpu_value=str(positions[gpu_key][0]["value"])
if gpu_value!="3":
    raise RuntimeError(f"old frozen command physical GPU differs: {gpu_value}")

wave_key=next(
    (
        key for key in (
            "--wave-index",
            "--wave_index",
        )
        if key in options or key in positions
    ),
    None,
)
if wave_key is None:
    raise RuntimeError("runner lacks an explicit wave-index option")

# Determine whether runner has a direct previous-continuation/snapshot input.
state_input_candidates=(
    "--source-continuation",
    "--source-continuation-artifact",
    "--previous-continuation",
    "--previous-continuation-artifact",
    "--continuation-artifact",
    "--resume-continuation",
    "--resume-from-continuation",
    "--source-snapshot-manifest",
    "--snapshot-manifest",
    "--resume-snapshot-manifest",
)
supported_state_inputs=[
    key for key in state_input_candidates
    if key in options
]

# Inspect source for direct latest-snapshot discovery. We only accept it when
# the runner explicitly references latest_snapshot_by_root or the continuation
# contract; otherwise we do not risk reusing a pre-R14 source binding.
runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
discovers_latest_snapshot=(
    "latest_snapshot_by_root" in runner_source
    or "interleaved_mcts_continuations" in runner_source
    or "source_continuation" in runner_source
)

command_tokens=list(tokens)
command_tokens=replace_option(
    command_tokens,
    simulation_key,
    "1",
)
command_tokens=add_or_replace(
    command_tokens,
    wave_key,
    str(canary_wave),
)

state_binding_mode=None
state_binding_key=None
if supported_state_inputs:
    # Prefer a continuation artifact over a generic snapshot-manifest option.
    priority={name:idx for idx,name in enumerate(state_input_candidates)}
    supported_state_inputs.sort(key=lambda key:priority[key])
    state_binding_key=supported_state_inputs[0]
    command_tokens=add_or_replace(
        command_tokens,
        state_binding_key,
        str(LATEST_CONTINUATION),
    )
    state_binding_mode="LATEST_CONTINUATION_ARTIFACT"
elif discovers_latest_snapshot:
    # Preserve runner's own latest-state discovery, but record that no state
    # argument was changed.
    state_binding_mode="RUNNER_INTERNAL_LATEST_STATE_DISCOVERY"
else:
    state_binding_mode="UNSAFE_OLD_STATE_BINDING"

safe_to_freeze=state_binding_mode!="UNSAFE_OLD_STATE_BINDING"

# Keep all other search/runtime parameters identical. The only intended
# mutations are simulations/root, wave-index, and optional state input.
old_positions=option_positions(tokens)
new_positions=option_positions(command_tokens)

def option_value(mapping,key):
    rows=mapping.get(key) or []
    return None if len(rows)!=1 else rows[0]["value"]

changed_options={}
all_keys=sorted(set(old_positions)|set(new_positions))
for key in all_keys:
    before=option_value(old_positions,key)
    after=option_value(new_positions,key)
    if before!=after:
        changed_options[key]={
            "before":before,
            "after":after,
        }

allowed_changes={simulation_key,wave_key}
if state_binding_key:
    allowed_changes.add(state_binding_key)
unexpected_changes=sorted(set(changed_options)-allowed_changes)
if unexpected_changes:
    raise RuntimeError(
        "unexpected canary command option changes: "
        +json.dumps(unexpected_changes)
    )

# Quote every token for a deterministic executable shell command.
rendered=" \\\n  ".join(shlex.quote(token) for token in command_tokens)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# Frozen small GPU3 continuation canary. Execute exactly once only after\n"
    "# reviewing the accompanying manifest.\n"
    +rendered
    +"\n"
)
command_sha=hashlib.sha256(command_text.encode("utf-8")).hexdigest()

guard_dir=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/command_sha
guard_exists=guard_dir.exists()

manifest={
    "contract":"r46-r14-r4-r3-r3-r4-small-gpu3-canary-freeze-v1",
    "freeze_only":True,
    "safe_to_execute":(
        safe_to_freeze
        and not guard_exists
    ),
    "patched_source_sha256":
        "4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159",
    "patch_test_sha256":
        "05edee3c4f5793329e48690ad45480e07f036fefb908fe8e3b6cc09940236f86",
    "latest_continuation":{
        "path":str(LATEST_CONTINUATION),
        "sha256":LATEST_CONTINUATION_SHA,
    },
    "latest_persisted_wave_index":latest_wave,
    "canary_wave_index":canary_wave,
    "root_count":10,
    "simulations_per_root":1,
    "total_simulations":10,
    "physical_gpu_id":3,
    "state_binding_mode":state_binding_mode,
    "state_binding_key":state_binding_key,
    "runner_supported_state_inputs":supported_state_inputs,
    "runner_discovers_latest_snapshot":discovers_latest_snapshot,
    "changed_options":changed_options,
    "command_sha256":command_sha,
    "execution_guard_path":str(guard_dir),
    "execution_guard_exists":guard_exists,
    "latest_snapshot_paths":latest_snapshot_paths,
    "canary_objectives":[
        "Four previously childless-expanded roots gain at least one child or otherwise leave the permanent inherited-fallback state.",
        "Working roots preserve existing children and tree evidence.",
        "Every root receives exactly one simulation.",
        "Same-tree visit/value statistics remain continuous from the latest persisted wave.",
        "Exactly-once terminal/backup identities are not duplicated.",
    ],
}
MANIFEST.write_text(
    json.dumps(manifest,indent=2,sort_keys=True),
    encoding="utf-8",
)

if safe_to_freeze:
    COMMAND.write_text(command_text,encoding="utf-8")
    COMMAND.chmod(0o750)

classification=(
    "SMALL_GPU3_CANARY_COMMAND_FROZEN_FROM_LATEST_PERSISTED_STATE"
    if safe_to_freeze and not guard_exists
    else
    "CANARY_EXECUTION_FINGERPRINT_ALREADY_GUARDED"
    if safe_to_freeze and guard_exists
    else
    "RUNNER_LATEST_STATE_BINDING_NOT_PROVEN_FREEZE_BLOCKED"
)
next_action=(
    "R46_R14_R4_R3_R3_R5_EXECUTE_SMALL_GPU3_CANARY_EXACTLY_ONCE"
    if classification=="SMALL_GPU3_CANARY_COMMAND_FROZEN_FROM_LATEST_PERSISTED_STATE"
    else
    "R46_R14_R4_R3_R3_R4_R1_TRACE_RUNNER_LATEST_STATE_INPUT"
)

report={
    "contract":"r46-r14-r4-r3-r3-r4-small-gpu3-canary-freeze-audit-v1",
    "audit_mode":"FREEZE_ONLY_NO_GPU_NO_SEARCH",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "post_patch_regression_passed":True,
        "patched_source_sha_exact":True,
        "patch_test_sha_exact":True,
        "latest_continuation_sha_exact":True,
        "latest_snapshot_root_count_10":len(latest_snapshot_paths)==10,
        "latest_snapshot_single_wave":True,
        "canary_wave_is_latest_plus_one":canary_wave==latest_wave+1,
        "physical_gpu3_preserved":gpu_value=="3",
        "simulations_per_root_set_to_1":
            str(option_value(new_positions,simulation_key))=="1",
        "only_expected_command_options_changed":
            not unexpected_changes,
        "latest_state_binding_proven":safe_to_freeze,
        "execution_guard_absent":not guard_exists,
    },
    "manifest":manifest,
    "command_path":str(COMMAND) if safe_to_freeze else None,
    "command_sha256":command_sha if safe_to_freeze else None,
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
print("STATE_BINDING_MODE="+str(m["state_binding_mode"]))
print("LATEST_PERSISTED_WAVE_INDEX="+str(m["latest_persisted_wave_index"]))
print("CANARY_WAVE_INDEX="+str(m["canary_wave_index"]))
print("ROOT_COUNT="+str(m["root_count"]))
print("SIMULATIONS_PER_ROOT="+str(m["simulations_per_root"]))
print("TOTAL_SIMULATIONS="+str(m["total_simulations"]))
print("PHYSICAL_GPU_ID="+str(m["physical_gpu_id"]))
print("CHANGED_OPTIONS="+json.dumps(m["changed_options"],sort_keys=True))
print("COMMAND_SHA256="+str(d["command_sha256"]))
print("COMMAND="+str(d["command_path"]))
print("MANIFEST="+str(sys.argv[1]).replace(
    "r46_r14_r4_r3_r3_r4_canary_freeze.json",
    "r46_r14_small_gpu3_canary_manifest.json",
))
PY

echo "REPORT=$REPORT"
echo "REPORT_DIR=$OUT"
