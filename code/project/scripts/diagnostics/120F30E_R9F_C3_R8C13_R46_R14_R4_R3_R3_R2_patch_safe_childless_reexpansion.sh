#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_safe_childless_reexpansion_${STAMP}"
LOG="$OUT/patch_and_test.log"

SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
SNAPSHOT_SOURCE="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
EXECUTOR_SOURCE="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
TEST="$PROJECT/tests/unit/mcts/test_childless_expanded_retry_contract.py"

mkdir -p "$OUT/before" "$OUT/after"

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

LATEST_AUDIT="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R1_trace_childless_expanded_poison_origin_*'
)"
[ -n "${LATEST_AUDIT:-}" ] && [ -d "$LATEST_AUDIT" ] \
  || fail 2 "R46_R14_R4_R3_R3_R1_RUN_DIR_NOT_FOUND"

AUDIT_REPORT="$LATEST_AUDIT/r46_r14_r4_r3_r3_poison_origin.json"

for f in "$AUDIT_REPORT" "$SOURCE" "$SNAPSHOT_SOURCE" "$EXECUTOR_SOURCE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

SOURCE_SHA_BEFORE="$(sha256sum "$SOURCE" | awk '{print $1}')"
SNAPSHOT_SHA_BEFORE="$(sha256sum "$SNAPSHOT_SOURCE" | awk '{print $1}')"
EXECUTOR_SHA_BEFORE="$(sha256sum "$EXECUTOR_SOURCE" | awk '{print $1}')"

cp -a "$SOURCE" "$OUT/before/resumable_search_wave.py"
if [ -e "$TEST" ]; then
  cp -a "$TEST" "$OUT/before/test_childless_expanded_retry_contract.py"
  TEST_EXISTED_BEFORE=true
else
  TEST_EXISTED_BEFORE=false
fi

rollback() {
  cp -a "$OUT/before/resumable_search_wave.py" "$SOURCE"
  if [ "$TEST_EXISTED_BEFORE" = true ]; then
    cp -a "$OUT/before/test_childless_expanded_retry_contract.py" "$TEST"
  else
    rm -f "$TEST"
  fi
}

trap 'rc=$?; if [ "$rc" -ne 0 ]; then rollback; echo "ROLLBACK=true"; echo "FAILED_RC=$rc"; echo "LOG=$LOG"; fi' EXIT

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$AUDIT_REPORT" "$SOURCE" "$TEST" \
  >"$LOG" 2>&1 <<'PY'
from __future__ import annotations

import ast
import json
import pathlib
import re
import sys

audit_path=pathlib.Path(sys.argv[1]).resolve()
source_path=pathlib.Path(sys.argv[2]).resolve()
test_path=pathlib.Path(sys.argv[3]).resolve()

audit=json.loads(audit_path.read_text(encoding="utf-8"))
expected={
    "FIRST_POISON_SNAPSHOT_FOUND_ALL_DEAD_ROOTS_SOURCE_WRITE_CONTRACT_PROVEN_HISTORY_PREDECESSOR_PARTIAL",
    "FIRST_POISON_TRANSITION_HISTORY_AND_SAMPLE_NONE_CHILDLESS_EXPANDED_WRITE_CONTRACT_PROVEN",
    "SAMPLE_NONE_TO_CHILDLESS_EXPANDED_TO_PERMANENT_FALLBACK_SOURCE_CONTRACT_PROVEN_HISTORY_INCOMPLETE",
}
if audit.get("classification") not in expected:
    raise RuntimeError(
        "repair preflight poison-origin classification differs: "
        +str(audit.get("classification"))
    )

checks=audit.get("checks") or {}
for key in (
    "r2_r2_r6_root_cause_proven",
    "sample_none_expanded_true_writer_found",
    "childless_expanded_fallback_guard_found",
    "poison_source_contract_proven",
):
    if checks.get(key) is not True:
        raise RuntimeError(f"repair preflight check false: {key}")

source=source_path.read_text(encoding="utf-8")
tree=ast.parse(source)
pmap={}
for parent in ast.walk(tree):
    for child in ast.iter_child_nodes(parent):
        pmap[child]=parent

def seg(node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

execute=next(
    (
        node for node in ast.walk(tree)
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="execute_resumable_search_wave"
    ),
    None,
)
if execute is None:
    raise RuntimeError("execute_resumable_search_wave not found")

fallback_nodes=[]
for node in ast.walk(execute):
    if not isinstance(node,ast.If):
        continue
    test=seg(node.test)
    body="\n".join(seg(x) for x in node.body)
    if (
        "leaf.expanded" in test
        and "leaf.children" in test
        and "INHERITED_TERMINAL_FALLBACK" in body
    ):
        fallback_nodes.append(node)

if len(fallback_nodes)!=1:
    raise RuntimeError(
        f"childless-expanded fallback branch count={len(fallback_nodes)}"
    )
fallback=fallback_nodes[0]
if fallback.orelse:
    raise RuntimeError("childless-expanded fallback unexpectedly has else")

poison_writes=[]
for node in ast.walk(execute):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    if not any(seg(target)=="leaf.expanded" for target in targets):
        continue
    if node.value is None or seg(node.value)!="True":
        continue
    cur=node
    conditions=[]
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.If):
            conditions.append(seg(cur.test))
    if any("sample is None" in value for value in conditions):
        poison_writes.append(node)

if len(poison_writes)!=1:
    raise RuntimeError(
        f"sample=None leaf.expanded=True writer count={len(poison_writes)}"
    )

if "_prepare_childless_expanded_retry" in source:
    raise RuntimeError("safe childless retry helper already exists")

helper = '''
def _prepare_childless_expanded_retry(node) -> bool:
    # expanded=True alone is not permanent exhaustion. A childless node with
    # remaining mutation budget is retryable. Only expanded is changed;
    # visits/value_sum/cached_value/mutation_history/packing evidence remain.
    if (
        not bool(node.expanded)
        or bool(node.children)
        or int(node.remaining_budget) <= 0
    ):
        return False
    node.expanded = False
    return True


'''

source_lines=source.splitlines(keepends=True)
insert_offset=sum(len(line) for line in source_lines[:execute.lineno-1])
with_helper=source[:insert_offset]+helper+source[insert_offset:]

start=sum(len(line) for line in source_lines[:fallback.lineno-1])
end=sum(len(line) for line in source_lines[:fallback.end_lineno])
original_fallback=source[start:end]
fb_lines=original_fallback.splitlines()
if len(fb_lines)<2:
    raise RuntimeError("fallback source block too short")

indent=re.match(r"^(\s*)",fb_lines[0]).group(1)
replacement_lines=[
    f"{indent}if leaf.expanded and not leaf.children:",
    f"{indent}    if not _prepare_childless_expanded_retry(leaf):",
]
replacement_lines.extend("    "+line for line in fb_lines[1:])
replacement="\n".join(replacement_lines)
if original_fallback.endswith("\n"):
    replacement+="\n"

if with_helper.count(original_fallback)!=1:
    raise RuntimeError(
        f"fallback block textual match count={with_helper.count(original_fallback)}"
    )
patched=with_helper.replace(original_fallback,replacement,1)

patched_tree=ast.parse(patched)
compile(patched_tree,str(source_path),"exec")

helper_fn=next(
    (
        node for node in patched_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="_prepare_childless_expanded_retry"
    ),
    None,
)
if helper_fn is None:
    raise RuntimeError("retry helper missing after patch")

assignments=[]
for node in ast.walk(helper_fn):
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        assignments.extend(ast.unparse(target) for target in targets)

if assignments != ["node.expanded"]:
    raise RuntimeError(
        "retry helper mutates unexpected fields: "
        +json.dumps(assignments)
    )

patched_execute=next(
    (
        node for node in ast.walk(patched_tree)
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="execute_resumable_search_wave"
    ),
    None,
)
execute_text=ast.unparse(patched_execute)
if "_prepare_childless_expanded_retry(leaf)" not in execute_text:
    raise RuntimeError("patched execute does not invoke retry helper")
if "INHERITED_TERMINAL_FALLBACK" not in execute_text:
    raise RuntimeError("inherited terminal fallback removed unexpectedly")

source_path.write_text(patched,encoding="utf-8")

test_path.parent.mkdir(parents=True,exist_ok=True)
test_path.write_text(
'''from types import SimpleNamespace

from foldbindrl.mcts.resumable_search_wave import (
    _prepare_childless_expanded_retry,
)


def _node(*, expanded=True, children=None, remaining_budget=12):
    return SimpleNamespace(
        expanded=expanded,
        children={} if children is None else children,
        remaining_budget=remaining_budget,
        visits=64,
        value_sum=-12.5,
        cached_value=-0.4,
        mutation_history=(("A", 1, "V"),),
        viable_packing_fingerprints=("packing-a",),
        terminal_compatible_packing_fingerprints=("packing-a",),
    )


def test_childless_expanded_positive_budget_reopens_without_erasing_evidence():
    node = _node()
    before = {
        "children": node.children,
        "visits": node.visits,
        "value_sum": node.value_sum,
        "cached_value": node.cached_value,
        "mutation_history": node.mutation_history,
        "viable_packing_fingerprints": node.viable_packing_fingerprints,
        "terminal_compatible_packing_fingerprints":
            node.terminal_compatible_packing_fingerprints,
    }

    assert _prepare_childless_expanded_retry(node) is True
    assert node.expanded is False
    assert node.children is before["children"]
    assert node.visits == before["visits"]
    assert node.value_sum == before["value_sum"]
    assert node.cached_value == before["cached_value"]
    assert node.mutation_history == before["mutation_history"]
    assert node.viable_packing_fingerprints == before["viable_packing_fingerprints"]
    assert (
        node.terminal_compatible_packing_fingerprints
        == before["terminal_compatible_packing_fingerprints"]
    )


def test_budget_exhausted_childless_expanded_remains_fallback_eligible():
    node = _node(remaining_budget=0)
    assert _prepare_childless_expanded_retry(node) is False
    assert node.expanded is True


def test_existing_children_are_never_reopened():
    node = _node(children={"action": object()})
    assert _prepare_childless_expanded_retry(node) is False
    assert node.expanded is True


def test_unexpanded_node_is_not_modified():
    node = _node(expanded=False)
    assert _prepare_childless_expanded_retry(node) is False
    assert node.expanded is False
''',
    encoding="utf-8",
)

test_tree=ast.parse(test_path.read_text(encoding="utf-8"))
compile(test_tree,str(test_path),"exec")

print("PATCH_AST=PASS")
print("RETRY_HELPER_CONTRACT=PASS")
print("SAMPLE_NONE_WRITER_PRESERVED=PASS")
print("TEST_FILE_CREATED=PASS")
PY

"$PYTHON" -m py_compile "$SOURCE" "$TEST" >>"$LOG" 2>&1

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" -m pytest -q "$TEST" >>"$LOG" 2>&1

mapfile -t RELATED_TESTS < <(
  grep -RIl \
    -E 'resumable_search_wave|INHERITED_TERMINAL_FALLBACK' \
    "$PROJECT/tests/unit" 2>/dev/null \
  | grep -v 'test_childless_expanded_retry_contract.py' \
  | head -20 || true
)

if [ "${#RELATED_TESTS[@]}" -gt 0 ]; then
  PYTHONPATH="$PROJECT/src:$PROJECT" \
  "$PYTHON" -m pytest -q "${RELATED_TESTS[@]}" >>"$LOG" 2>&1
fi

SOURCE_SHA_AFTER="$(sha256sum "$SOURCE" | awk '{print $1}')"
SNAPSHOT_SHA_AFTER="$(sha256sum "$SNAPSHOT_SOURCE" | awk '{print $1}')"
EXECUTOR_SHA_AFTER="$(sha256sum "$EXECUTOR_SOURCE" | awk '{print $1}')"
TEST_SHA_AFTER="$(sha256sum "$TEST" | awk '{print $1}')"

[ "$SOURCE_SHA_AFTER" != "$SOURCE_SHA_BEFORE" ] \
  || fail 3 "RESUMABLE_SEARCH_WAVE_SOURCE_UNCHANGED"

[ "$SNAPSHOT_SHA_AFTER" = "$SNAPSHOT_SHA_BEFORE" ] \
  || fail 3 "SNAPSHOT_SOURCE_CHANGED_UNEXPECTEDLY"

[ "$EXECUTOR_SHA_AFTER" = "$EXECUTOR_SHA_BEFORE" ] \
  || fail 3 "PACKING_PUCT_EXECUTOR_CHANGED_UNEXPECTEDLY"

cp -a "$SOURCE" "$OUT/after/resumable_search_wave.py"
cp -a "$TEST" "$OUT/after/test_childless_expanded_retry_contract.py"

trap - EXIT

echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R2_STATUS=PASS"
echo "CLASSIFICATION=SAFE_CHILDLESS_REEXPANSION_PATCHED_WITH_DERIVED_BUDGET_EXHAUSTION_CONTRACT"
echo "SOURCE_MODIFIED=true"
echo "MODIFIED_SOURCE=$SOURCE"
echo "CREATED_TEST=$TEST"
echo "SOURCE_SHA_BEFORE=$SOURCE_SHA_BEFORE"
echo "SOURCE_SHA_AFTER=$SOURCE_SHA_AFTER"
echo "TEST_SHA=$TEST_SHA_AFTER"
echo "SNAPSHOT_SOURCE_UNCHANGED=true"
echo "PACKING_PUCT_EXECUTOR_UNCHANGED=true"
echo "EXHAUSTION_CONTRACT=CHILDLESS_EXPANDED_RETRY_IF_REMAINING_BUDGET_GT_0"
echo "EXACTLY_ONCE_BACKUP_CODE_UNCHANGED=true"
echo "TERMINAL_REWARD_CODE_UNCHANGED=true"
echo "CHECKPOINT_CODE_UNCHANGED=true"
echo "MCTS_SEARCH_EXECUTED=false"
echo "GPU_USED=false"
echo "TARGETED_TESTS=PASS"
echo "BACKUP_DIR=$OUT/before"
echo "LOG=$LOG"
echo "NEXT=R46_R14_R4_R3_R3_R3_READ_ONLY_POST_PATCH_REGRESSION_AND_4_DEAD_ROOT_REPLAY"
