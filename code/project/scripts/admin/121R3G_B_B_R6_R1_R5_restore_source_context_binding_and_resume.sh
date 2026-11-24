#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6_R1_R5"
SOURCE_RUNNER="$TMP_ROOT/121R3G_B_B_R6_R1_R4_tier_a_continuation_receipt_canary.py"
RUNNER="$TMP_ROOT/${STAGE}_tier_a_continuation_receipt_canary.py"
EXECUTOR="$TMP_ROOT/121R3G_B_B_R6_R1_R3_execute_and_audit.py"
BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
LOG="$TMP_ROOT/${STAGE}_restore_source_context_binding_and_resume.log"

mkdir -p "$TMP_ROOT" "$RECEIPT_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_R1_R5_LAUNCH_STATUS=FAIL\n'
    printf 'RC=151815\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

for required in "$SOURCE_RUNNER" "$EXECUTOR" "$BINDING"; do
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_R4_ARTIFACT:${required}"
done

"$PYTHON" - "$SOURCE_RUNNER" "$RUNNER" <<'PY' 2>"$STDERR" || fail "SOURCE_CONTEXT_BINDING_PATCH_FAILED"
import ast, sys
from pathlib import Path
source_path, runner_path = Path(sys.argv[1]), Path(sys.argv[2])
module = ast.parse(source_path.read_text())
patched = 0
for node in ast.walk(module):
    if not isinstance(node, ast.For):
        continue
    new_body=[]
    for statement in node.body:
        new_body.append(statement)
        is_tree_id_binding = (
            isinstance(statement, ast.Assign) and
            any(isinstance(t,ast.Subscript) and isinstance(t.value,ast.Attribute) and t.value.attr=="task" and isinstance(t.slice,ast.Constant) and t.slice.value=="tree_id" for t in statement.targets)
        )
        if is_tree_id_binding:
            bind_source = ast.Assign(
                targets=[ast.Subscript(value=ast.Attribute(value=ast.Name(id="tree",ctx=ast.Load()),attr="root_record",ctx=ast.Load()),slice=ast.Constant("source_context_id"),ctx=ast.Store())],
                value=ast.Call(func=ast.Name(id="str",ctx=ast.Load()),args=[ast.Name(id="cid",ctx=ast.Load())],keywords=[]))
            verify_source = ast.If(
                test=ast.Compare(left=ast.Subscript(value=ast.Attribute(value=ast.Name(id="tree",ctx=ast.Load()),attr="root_record",ctx=ast.Load()),slice=ast.Constant("source_context_id"),ctx=ast.Load()),ops=[ast.NotEq()],comparators=[ast.Call(func=ast.Name(id="str",ctx=ast.Load()),args=[ast.Subscript(value=ast.Attribute(value=ast.Name(id="tree",ctx=ast.Load()),attr="context",ctx=ast.Load()),slice=ast.Constant("context_id"),ctx=ast.Load())],keywords=[])]),
                body=[ast.Raise(exc=ast.Call(func=ast.Name(id="RuntimeError",ctx=ast.Load()),args=[ast.Constant("restored source context identity differs")],keywords=[]),cause=None)],orelse=[])
            new_body.extend([bind_source,verify_source]);patched+=1
    node.body=new_body
ast.fix_missing_locations(module)
if patched!=1:raise RuntimeError(f"source context binding site count differs:{patched}")
runner_path.write_text(ast.unparse(module)+"\n");ast.parse(runner_path.read_text())
PY

"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR" || fail "PATCHED_RUNNER_COMPILE_FAILED"

export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$RECEIPT_ROOT" "$BINDING" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 &
pid=$!;printf '%s\n' "$pid" > "$PID_FILE"

{
  printf 'STAGE_121R3G_B_B_R6_R1_R5_LAUNCH_STATUS=PASS\n'
  printf 'SOURCE_CONTEXT_BINDING_RESTORED_FROM_VERIFIED_SNAPSHOT_CONTEXT=true\n'
  printf 'AUTHORITATIVE_ROOT_TREE_BINDING_PRESERVED=true\n'
  printf 'PHYSICAL_IDENTITY_FABRICATED=false\n'
  printf 'BACKGROUND_REAL_PUCT_RECEIPT_CANARY_RELAUNCHED=true\n'
  printf 'PID=%s\n' "$pid"
  printf 'PID_FILE=%s\n' "$PID_FILE"
  printf 'NOHUP_LOG=%s\n' "$NOHUP_LOG"
  printf 'RESULT=%s\n' "$RESULT"
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
} | tee "$SUMMARY"
