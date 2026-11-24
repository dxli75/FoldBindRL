#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_build_latest_snapshot_canary_wrapper_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r4_r2_wrapper_build.json"
MANIFEST="$OUT/r46_r14_latest_snapshot_canary_manifest.json"
COMMAND="$OUT/r46_r14_small_gpu3_canary_command.sh"

ORIGINAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"

PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
PATCH_TEST="$PROJECT/tests/unit/mcts/test_childless_expanded_retry_contract.py"

EXPECTED_SOURCE_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_TEST_SHA="05edee3c4f5793329e48690ad45480e07f036fefb908fe8e3b6cc09940236f86"
EXPECTED_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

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
LATEST_STATE_AUDIT="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4_R1_audit_runner_internal_wave_and_state_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"

for pair in \
  "POSTPATCH:$LATEST_POSTPATCH" \
  "STATE_AUDIT:$LATEST_STATE_AUDIT" \
  "RUNTIME:$LATEST_RUNTIME" \
  "PERSIST:$LATEST_PERSIST"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_RUN_DIR_NOT_FOUND"
done

POSTPATCH_REPORT="$LATEST_POSTPATCH/r46_r14_r4_r3_r3_r3_post_patch_regression.json"
STATE_AUDIT_REPORT="$LATEST_STATE_AUDIT/r46_r14_r4_r3_r3_r4_r1_runner_state_audit.json"
OLD_COMMAND="$LATEST_RUNTIME/r46_r14_frozen_execution_command.sh"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

for f in "$ORIGINAL_RUNNER" "$PATCHED_SOURCE" "$PATCH_TEST" \
         "$POSTPATCH_REPORT" "$STATE_AUDIT_REPORT" "$OLD_COMMAND" \
         "$PERSIST_REPORT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

SOURCE_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"
TEST_SHA="$(sha256sum "$PATCH_TEST" | awk '{print $1}')"
RUNNER_SHA="$(sha256sum "$ORIGINAL_RUNNER" | awk '{print $1}')"

[ "$SOURCE_SHA" = "$EXPECTED_SOURCE_SHA" ] \
  || fail 2 "PATCHED_SOURCE_SHA_DIFFERS:$SOURCE_SHA"
[ "$TEST_SHA" = "$EXPECTED_TEST_SHA" ] \
  || fail 2 "PATCH_TEST_SHA_DIFFERS:$TEST_SHA"
[ "$RUNNER_SHA" = "$EXPECTED_RUNNER_SHA" ] \
  || fail 2 "ORIGINAL_RUNNER_SHA_DIFFERS:$RUNNER_SHA"

WRAPPER_EXISTED_BEFORE=false
if [ -e "$WRAPPER" ]; then
  WRAPPER_EXISTED_BEFORE=true
  cp -a "$WRAPPER" "$OUT/existing_canary_wrapper.before.py"
fi

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$POSTPATCH_REPORT" "$STATE_AUDIT_REPORT" \
  "$OLD_COMMAND" "$PERSIST_REPORT" "$ORIGINAL_RUNNER" \
  "$WRAPPER" "$MANIFEST" "$COMMAND" \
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
STATE_AUDIT_REPORT=pathlib.Path(sys.argv[3]).resolve()
OLD_COMMAND=pathlib.Path(sys.argv[4]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[5]).resolve()
ORIGINAL_RUNNER=pathlib.Path(sys.argv[6]).resolve()
WRAPPER=pathlib.Path(sys.argv[7]).resolve()
MANIFEST=pathlib.Path(sys.argv[8]).resolve()
COMMAND=pathlib.Path(sys.argv[9]).resolve()

WRAPPER_CONTRACT="r46-r14-latest-snapshot-canary-manifest-v1"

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

def line_offsets(source):
    lines=source.splitlines(keepends=True)
    offsets=[0]
    for line in lines:
        offsets.append(offsets[-1]+len(line))
    return lines,offsets

def line_start(offsets,lineno):
    return offsets[lineno-1]

def line_end(offsets,lineno):
    return offsets[lineno]

def parse_command(path:pathlib.Path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    merged=re.sub(r"\\\s*\n"," ",text)
    tokens=shlex.split(merged,comments=True,posix=True)
    if not tokens:
        raise RuntimeError("old frozen command empty")
    return text,tokens

def option_positions(tokens):
    out={}
    idx=0
    while idx<len(tokens):
        token=tokens[idx]
        if token.startswith("--"):
            if "=" in token:
                key,value=token.split("=",1)
                out.setdefault(key,[]).append(
                    {"index":idx,"mode":"EQUALS","value":value}
                )
            elif idx+1<len(tokens) and not tokens[idx+1].startswith("--"):
                out.setdefault(token,[]).append(
                    {"index":idx,"mode":"PAIR","value":tokens[idx+1]}
                )
                idx+=1
            else:
                out.setdefault(token,[]).append(
                    {"index":idx,"mode":"FLAG","value":True}
                )
        idx+=1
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
    if row["mode"]=="PAIR":
        tokens[row["index"]+1]=str(value)
    elif row["mode"]=="EQUALS":
        tokens[row["index"]]=f"{key}={value}"
    else:
        raise RuntimeError(f"option {key} is valueless flag")
    return tokens

def latest_snapshot_inventory(persist):
    latest=persist.get("latest_snapshot_by_root") or {}
    if len(latest)!=10:
        raise RuntimeError(f"latest snapshot root count={len(latest)}")
    rows={}
    waves=set()
    for root,row in sorted(latest.items()):
        if not isinstance(row,dict) or not isinstance(row.get("path"),str):
            raise RuntimeError(f"latest snapshot path absent for {root}")
        path=pathlib.Path(row["path"]).resolve()
        document=obj(path)
        wave=int(document["wave_index"])
        waves.add(wave)
        rows[root]={
            "path":str(path),
            "sha256":sha(path),
            "wave_index":wave,
            "snapshot_fingerprint":document.get("snapshot_fingerprint"),
            "search_workplan_sha256":document.get("search_workplan_sha256"),
            "checkpoint_sha256":document.get("checkpoint_sha256"),
        }
    if len(waves)!=1:
        raise RuntimeError(
            "latest snapshot waves differ: "+json.dumps(sorted(waves))
        )
    return rows,next(iter(waves))

postpatch=obj(POSTPATCH_REPORT)
state_audit=obj(STATE_AUDIT_REPORT)
persist=obj(PERSIST_REPORT)

if postpatch.get("classification") != \
   "PATCH_VERIFIED_ON_ALL_10_PERSISTED_ROOTS_DEAD_REOPEN_WORKING_UNTOUCHED":
    raise RuntimeError("post-patch regression classification differs")

if state_audit.get("classification") != \
   "RUNNER_OLD_COMMAND_NOT_BOUND_TO_LATEST_10_SNAPSHOTS_FREEZE_BLOCKED":
    raise RuntimeError("R3_R4_R1 state-audit classification differs")

state_checks=state_audit.get("checks") or {}
for key in (
    "internal_next_wave_proven",
    "latest_persisted_snapshot_count_10",
    "latest_persisted_single_wave",
    "physical_gpu3_preserved",
    "post_patch_regression_passed",
):
    if state_checks.get(key) is not True:
        raise RuntimeError(f"state-audit prerequisite false: {key}")

latest_snapshots,latest_wave=latest_snapshot_inventory(persist)
expected_canary_wave=latest_wave+1

manifest={
    "contract":WRAPPER_CONTRACT,
    "root_count":10,
    "source_wave_index":latest_wave,
    "expected_next_wave_index":expected_canary_wave,
    "root_snapshots":latest_snapshots,
    "patched_resumable_search_wave_sha256":
        "4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159",
    "original_continuation_runner_sha256":
        "f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e",
}
manifest_bytes=json.dumps(
    manifest,indent=2,sort_keys=True
).encode("utf-8")
MANIFEST.write_bytes(manifest_bytes)
manifest_sha=sha(MANIFEST)

source=ORIGINAL_RUNNER.read_text(encoding="utf-8",errors="ignore")
tree=ast.parse(source)
compile(tree,str(ORIGINAL_RUNNER),"exec")
pmap=parent_map(tree)
lines,offsets=line_offsets(source)

main=next(
    (
        node for node in tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="main"
    ),
    None,
)
if main is None:
    raise RuntimeError("runner main() not found")

# Find parse_args assignment.
parse_assignments=[]
for node in ast.walk(main):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    value=node.value
    if not isinstance(value,ast.Call):
        continue
    if call_name(value).split(".")[-1]!="parse_args":
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    if len(targets)!=1:
        continue
    parse_assignments.append((node,seg(source,targets[0])))

if len(parse_assignments)!=1:
    raise RuntimeError(
        f"parse_args assignment count={len(parse_assignments)}"
    )
parse_node,args_name=parse_assignments[0]

# Find parser variable from parse_args receiver.
if not isinstance(parse_node.value.func,ast.Attribute):
    raise RuntimeError("parse_args receiver is not attribute")
parser_expr=seg(source,parse_node.value.func.value)
if not parser_expr:
    raise RuntimeError("parser expression unresolved")

# Find the one restore_tree(document, ...) call in main.
restore_calls=[]
for node in ast.walk(main):
    if not isinstance(node,ast.Call):
        continue
    if call_name(node).split(".")[-1]!="restore_tree":
        continue
    if not node.args:
        continue
    if seg(source,node.args[0])=="document":
        restore_calls.append(node)

if len(restore_calls)!=1:
    raise RuntimeError(
        f"restore_tree(document) call count={len(restore_calls)}"
    )
restore_call=restore_calls[0]
restore_stmt=restore_call
while restore_stmt in pmap and not isinstance(
    pmap[restore_stmt],
    (ast.Assign,ast.AnnAssign,ast.Expr)
):
    restore_stmt=pmap[restore_stmt]
if restore_stmt in pmap and isinstance(
    pmap[restore_stmt],
    (ast.Assign,ast.AnnAssign,ast.Expr)
):
    restore_stmt=pmap[restore_stmt]

# Find next_wave_index = source_wave_index + 1.
next_wave_nodes=[]
for node in ast.walk(main):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    if not any(seg(source,target)=="next_wave_index" for target in targets):
        continue
    value="" if node.value is None else re.sub(
        r"\s+"," ",seg(source,node.value)
    ).strip()
    if value in {
        "source_wave_index + 1",
        "1 + source_wave_index",
    }:
        next_wave_nodes.append(node)

if len(next_wave_nodes)!=1:
    raise RuntimeError(
        f"next_wave_index=source_wave_index+1 count={len(next_wave_nodes)}"
    )
next_wave_node=next_wave_nodes[0]

# Insert the canary helper immediately before top-level main(). This is
# necessarily after the module docstring, all ``from __future__`` imports,
# and the normal import block, so future-import placement remains legal.
helper_insert_line=main.lineno

helper = '''
# R46_R14 canary-only latest-snapshot override. This wrapper is generated from
# the audited continuation runner and must not be used for formal production.
import json as _r46_json
import hashlib as _r46_hashlib
from pathlib import Path as _R46Path


def _r46_file_sha256(path: _R46Path) -> str:
    return _r46_hashlib.sha256(path.read_bytes()).hexdigest()


def _r46_load_latest_snapshot_manifest(path: _R46Path):
    path = path.resolve()
    document = _r46_json.loads(path.read_text(encoding="utf-8"))
    if document.get("contract") != "r46-r14-latest-snapshot-canary-manifest-v1":
        raise RuntimeError("latest-snapshot canary manifest contract differs")

    rows = document.get("root_snapshots")
    if not isinstance(rows, dict) or len(rows) != 10:
        raise RuntimeError("latest-snapshot canary manifest root count differs")

    snapshots = {}
    waves = set()
    for root_id, row in sorted(rows.items()):
        if not isinstance(row, dict):
            raise RuntimeError("latest-snapshot manifest row is not an object")
        snapshot_path = _R46Path(str(row["path"])).resolve()
        if not snapshot_path.is_file():
            raise RuntimeError(
                f"latest-snapshot file missing for root {root_id}: {snapshot_path}"
            )
        observed = _r46_file_sha256(snapshot_path)
        if observed != str(row["sha256"]):
            raise RuntimeError(
                f"latest-snapshot SHA differs for root {root_id}"
            )
        snapshot = _r46_json.loads(
            snapshot_path.read_text(encoding="utf-8")
        )
        if int(snapshot["wave_index"]) != int(row["wave_index"]):
            raise RuntimeError(
                f"latest-snapshot wave differs for root {root_id}"
            )
        snapshots[str(root_id)] = snapshot
        waves.add(int(snapshot["wave_index"]))

    if len(waves) != 1:
        raise RuntimeError("latest-snapshot manifest spans multiple waves")
    source_wave_index = next(iter(waves))
    if source_wave_index != int(document["source_wave_index"]):
        raise RuntimeError("manifest source wave identity differs")
    if source_wave_index + 1 != int(document["expected_next_wave_index"]):
        raise RuntimeError("manifest next-wave identity differs")
    return snapshots, source_wave_index, _r46_file_sha256(path)


'''

# Parse/args injections.
parse_indent=re.match(
    r"^(\s*)",
    lines[parse_node.lineno-1],
).group(1)

parser_arg_injection=(
    f'{parse_indent}{parser_expr}.add_argument('
    '"--latest-snapshot-manifest", '
    'type=_R46Path, required=True)\n'
)

after_parse_injection=(
    f"{parse_indent}_r46_snapshot_docs_by_root, "
    f"_r46_manifest_wave_index, _r46_manifest_sha256 = "
    f"_r46_load_latest_snapshot_manifest("
    f"{args_name}.latest_snapshot_manifest)\n"
)

# Restore override injected immediately before the statement containing
# restore_tree(document,...). root_id is proven in scope by restore keywords.
restore_stmt_line=restore_stmt.lineno
restore_indent=re.match(
    r"^(\s*)",
    lines[restore_stmt_line-1],
).group(1)
restore_override=(
    f'{restore_indent}document = '
    f'_r46_snapshot_docs_by_root.get(str(root_id))\n'
    f'{restore_indent}if document is None:\n'
    f'{restore_indent}    raise RuntimeError('
    f'f"latest-snapshot manifest lacks root {{root_id}}")\n'
)

wave_indent=re.match(
    r"^(\s*)",
    lines[next_wave_node.lineno-1],
).group(1)
wave_override=(
    f"{wave_indent}source_wave_index = "
    f"int(_r46_manifest_wave_index)\n"
)

edits=[
    (
        line_start(offsets,helper_insert_line),
        line_start(offsets,helper_insert_line),
        helper,
    ),
    (
        line_start(offsets,parse_node.lineno),
        line_start(offsets,parse_node.lineno),
        parser_arg_injection,
    ),
    (
        line_end(offsets,parse_node.end_lineno),
        line_end(offsets,parse_node.end_lineno),
        after_parse_injection,
    ),
    (
        line_start(offsets,restore_stmt_line),
        line_start(offsets,restore_stmt_line),
        restore_override,
    ),
    (
        line_start(offsets,next_wave_node.lineno),
        line_start(offsets,next_wave_node.lineno),
        wave_override,
    ),
]

patched=source
for start,end,replacement in sorted(
    edits,key=lambda item:item[0],reverse=True
):
    patched=patched[:start]+replacement+patched[end:]

patched_tree=ast.parse(patched)
compile(patched_tree,str(WRAPPER),"exec")

# Validate future-import placement. A module docstring may precede future
# imports, but the generated canary helper must never precede them.
body=list(patched_tree.body)
index=0
if (
    body
    and isinstance(body[0],ast.Expr)
    and isinstance(getattr(body[0],"value",None),ast.Constant)
    and isinstance(body[0].value.value,str)
):
    index=1

leading_future_lines=[]
while (
    index < len(body)
    and isinstance(body[index],ast.ImportFrom)
    and body[index].module=="__future__"
):
    leading_future_lines.append(body[index].lineno)
    index+=1

original_future_count=sum(
    1 for node in tree.body
    if isinstance(node,ast.ImportFrom)
    and node.module=="__future__"
)
if len(leading_future_lines)!=original_future_count:
    raise RuntimeError(
        "canary wrapper future-import placement differs: "
        f"original={original_future_count} "
        f"leading_after_patch={len(leading_future_lines)}"
    )

helper_node=next(
    (
        node for node in patched_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="_r46_file_sha256"
    ),
    None,
)
patched_main=next(
    (
        node for node in patched_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="main"
    ),
    None,
)
if helper_node is None or patched_main is None:
    raise RuntimeError("canary helper/main missing after wrapper patch")
if leading_future_lines and helper_node.lineno <= max(leading_future_lines):
    raise RuntimeError("canary helper inserted before future imports")
if helper_node.lineno >= patched_main.lineno:
    raise RuntimeError("canary helper was not inserted before main")

# Post-patch contract assertions.
patched_text=patched
required_fragments=(
    '--latest-snapshot-manifest',
    '_r46_load_latest_snapshot_manifest',
    '_r46_snapshot_docs_by_root.get(str(root_id))',
    'source_wave_index = int(_r46_manifest_wave_index)',
    'next_wave_index = source_wave_index + 1',
)
for fragment in required_fragments:
    if fragment not in patched_text:
        raise RuntimeError(
            "wrapper contract missing: "+fragment
        )

wrapper_tmp=WRAPPER.with_suffix(
    WRAPPER.suffix+".tmp.r46_r14"
)
wrapper_tmp.write_text(patched,encoding="utf-8")
tmp_tree=ast.parse(wrapper_tmp.read_text(encoding="utf-8"))
compile(tmp_tree,str(wrapper_tmp),"exec")
wrapper_tmp.replace(WRAPPER)

wrapper_sha=sha(WRAPPER)

# Build the canary command from the old known-good command:
# - replace original runner with wrapper
# - simulations/root: 32 -> 1
# - append latest manifest
old_text,tokens=parse_command(OLD_COMMAND)
runner_matches=[
    idx for idx,token in enumerate(tokens)
    if pathlib.Path(token).name==ORIGINAL_RUNNER.name
]
if len(runner_matches)!=1:
    raise RuntimeError(
        f"original runner token count={len(runner_matches)}"
    )
tokens[runner_matches[0]]=str(WRAPPER)

positions=option_positions(tokens)
sim_key=next(
    (
        key for key in (
            "--simulations-per-root",
            "--simulations_per_root",
        )
        if key in positions
    ),
    None,
)
if sim_key is None:
    raise RuntimeError("simulations-per-root option absent")
tokens=replace_option(tokens,sim_key,"1")
tokens.extend([
    "--latest-snapshot-manifest",
    str(MANIFEST),
])

new_positions=option_positions(tokens)
if str(option_value(new_positions,sim_key))!="1":
    raise RuntimeError("canary simulations-per-root did not become 1")

gpu_key=next(
    (
        key for key in (
            "--physical-gpu-id",
            "--physical_gpu_id",
            "--gpu-id",
        )
        if key in new_positions
    ),
    None,
)
if gpu_key is None or str(option_value(new_positions,gpu_key))!="3":
    raise RuntimeError("physical GPU3 binding differs")

rendered=" \\\n  ".join(shlex.quote(token) for token in tokens)
command_text=(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n\n"
    "# R46_R14 small GPU3 canary: latest wave-2 snapshots only.\n"
    "# Exactly 1 simulation per root; execute only through the one-time\n"
    "# execution stage after reviewing the freeze manifest.\n"
    +rendered
    +"\n"
)
COMMAND.write_text(command_text,encoding="utf-8")
COMMAND.chmod(0o750)
command_sha=sha(COMMAND)

guard_dir=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/command_sha
guard_exists=guard_dir.exists()

freeze_manifest={
    "contract":"r46-r14-r4-r3-r3-r4-r2-r1-latest-snapshot-canary-wrapper-v1",
    "freeze_only":True,
    "safe_to_execute":not guard_exists,
    "wrapper_path":str(WRAPPER),
    "wrapper_sha256":wrapper_sha,
    "original_runner_path":str(ORIGINAL_RUNNER),
    "original_runner_sha256":sha(ORIGINAL_RUNNER),
    "latest_snapshot_manifest_path":str(MANIFEST),
    "latest_snapshot_manifest_sha256":manifest_sha,
    "source_wave_index":latest_wave,
    "expected_canary_wave_index":expected_canary_wave,
    "root_count":10,
    "simulations_per_root":1,
    "total_simulations":10,
    "physical_gpu_id":3,
    "command_path":str(COMMAND),
    "command_sha256":command_sha,
    "execution_guard_path":str(guard_dir),
    "execution_guard_exists":guard_exists,
    "state_binding_mode":"EXACT_LATEST_10_SNAPSHOT_OVERRIDE",
    "formal_production_runner_modified":False,
    "canary_only_wrapper":True,
}
freeze_manifest_path=MANIFEST.with_name(
    "r46_r14_small_gpu3_canary_freeze_manifest.json"
)
freeze_manifest_path.write_text(
    json.dumps(freeze_manifest,indent=2,sort_keys=True),
    encoding="utf-8",
)

classification=(
    "LATEST_10_SNAPSHOT_CANARY_WRAPPER_AND_COMMAND_FROZEN"
    if not guard_exists
    else
    "CANARY_COMMAND_EXECUTION_FINGERPRINT_ALREADY_GUARDED"
)
next_action=(
    "R46_R14_R4_R3_R3_R5_EXECUTE_SMALL_GPU3_CANARY_EXACTLY_ONCE"
    if not guard_exists
    else
    "R46_R14_R4_R3_R3_R4_R3_AUDIT_EXISTING_EXECUTION_GUARD"
)

report={
    "contract":"r46-r14-r4-r3-r3-r4-r2-r1-wrapper-build-audit-v1",
    "audit_mode":"BUILD_CANARY_ONLY_WRAPPER_AND_FREEZE_COMMAND_NO_GPU",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "post_patch_regression_passed":True,
        "r3_r4_r1_freeze_block_reason_confirmed":True,
        "original_runner_sha_exact":
            sha(ORIGINAL_RUNNER)
            =="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e",
        "latest_snapshot_count_10":len(latest_snapshots)==10,
        "latest_snapshot_single_wave":True,
        "wrapper_python_compile_passed":True,
        "wrapper_requires_latest_snapshot_manifest":True,
        "wrapper_overrides_restore_document_by_root":True,
        "wrapper_overrides_source_wave_index":True,
        "next_wave_still_source_plus_one":True,
        "simulations_per_root_1":True,
        "physical_gpu3_preserved":True,
        "execution_guard_absent":not guard_exists,
    },
    "latest_snapshot_manifest":manifest,
    "freeze_manifest":freeze_manifest,
    "freeze_manifest_path":str(freeze_manifest_path),
    "source_modified":False,
    "formal_runner_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" -m py_compile "$WRAPPER"

"$PYTHON" - "$REPORT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("AUDIT_MODE="+d["audit_mode"])
print("SOURCE_MODIFIED=false")
print("FORMAL_RUNNER_MODIFIED=false")
print("PRODUCTION_CACHE_MODIFIED=false")
print("GPU_USED=false")
print("SEARCH_EXECUTED=false")
print("PREVIOUS_R3_R4_R2_FAILURE=CANARY_HELPER_INSERTED_BEFORE_FUTURE_IMPORT")
print("CANARY_HELPER_INSERTION=IMMEDIATELY_BEFORE_MAIN")
print("PREEXISTING_CANARY_WRAPPER_BACKED_UP=true")
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
m=d["freeze_manifest"]
print("STATE_BINDING_MODE="+m["state_binding_mode"])
print("SOURCE_WAVE_INDEX="+str(m["source_wave_index"]))
print("EXPECTED_CANARY_WAVE_INDEX="+str(m["expected_canary_wave_index"]))
print("ROOT_COUNT="+str(m["root_count"]))
print("SIMULATIONS_PER_ROOT="+str(m["simulations_per_root"]))
print("TOTAL_SIMULATIONS="+str(m["total_simulations"]))
print("PHYSICAL_GPU_ID="+str(m["physical_gpu_id"]))
print("WRAPPER_SHA256="+m["wrapper_sha256"])
print("SNAPSHOT_MANIFEST_SHA256="+m["latest_snapshot_manifest_sha256"])
print("COMMAND_SHA256="+m["command_sha256"])
print("WRAPPER="+m["wrapper_path"])
print("SNAPSHOT_MANIFEST="+m["latest_snapshot_manifest_path"])
print("COMMAND="+m["command_path"])
print("FREEZE_MANIFEST="+d["freeze_manifest_path"])
PY

echo "REPORT=$REPORT"
echo "REPORT_DIR=$OUT"
