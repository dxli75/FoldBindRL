#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6_R1_R4"
SOURCE_RUNNER="$TMP_ROOT/121R3G_B_B_R6_R1_R3_tier_a_continuation_receipt_canary.py"
RUNNER="$TMP_ROOT/${STAGE}_tier_a_continuation_receipt_canary.py"
EXECUTOR="$TMP_ROOT/121R3G_B_B_R6_R1_R3_execute_and_audit.py"
BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
LOG="$TMP_ROOT/${STAGE}_fix_environment_tree_identity_binding_and_resume.log"

mkdir -p "$TMP_ROOT" "$RECEIPT_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_R1_R4_LAUNCH_STATUS=FAIL\n'
    printf 'RC=151814\n'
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
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_R3_ARTIFACT:${required}"
done

"$PYTHON" - "$SOURCE_RUNNER" "$RUNNER" <<'PY' 2>"$STDERR" || fail "ENVIRONMENT_BINDING_PATCH_FAILED"
import ast, sys
from pathlib import Path
source_path, runner_path = Path(sys.argv[1]), Path(sys.argv[2])
module = ast.parse(source_path.read_text())
patched = 0
class Patch(ast.NodeTransformer):
    def visit_Subscript(self, node):
        global patched
        self.generic_visit(node)
        if isinstance(node.value, ast.Name) and node.value.id == "os" and isinstance(node.slice, ast.Constant) and node.slice.value == "R6_AUTHORITATIVE_TREE_ID":
            node.value = ast.Attribute(value=ast.Name(id="os", ctx=ast.Load()), attr="environ", ctx=ast.Load())
            patched += 1
        return node
module = Patch().visit(module)
ast.fix_missing_locations(module)
if patched != 1:
    raise RuntimeError(f"environment tree identity patch count differs: {patched}")
runner_path.write_text(ast.unparse(module) + "\n")
ast.parse(runner_path.read_text())
PY

"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR" || fail "PATCHED_RUNNER_COMPILE_FAILED"

export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$RECEIPT_ROOT" "$BINDING" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 &
pid=$!
printf '%s\n' "$pid" > "$PID_FILE"

{
  printf 'STAGE_121R3G_B_B_R6_R1_R4_LAUNCH_STATUS=PASS\n'
  printf 'TREE_ID_ENVIRONMENT_BINDING_REPAIRED=true\n'
  printf 'AUTHORITATIVE_TREE_IDENTITY_PRESERVED=true\n'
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
