#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6_R1_R2"
SOURCE="$PROJECT/scripts/diagnostics/run_r2v_r4_r11_tier_a_continuation.py"
RUNNER="$TMP_ROOT/${STAGE}_tier_a_continuation_receipt_canary.py"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"
RAW_ROOT="$PROJECT/cache/on_demand_raw_packing_evidence"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
LOG="$TMP_ROOT/${STAGE}_launch_exact_tier_a_continuation_receipt_canary.log"

mkdir -p "$TMP_ROOT" "$RECEIPT_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_R1_R2_LAUNCH_STATUS=FAIL\n'
    printf 'RC=151812\n'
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

[[ -f "$SOURCE" ]] || fail "MISSING_EXECUTING_TIER_A_CONTINUATION_ENTRYPOINT"
[[ -f "$TMP_ROOT/121R2V_R4_R11_initial_samples.pt" ]] || fail "MISSING_AUTHORITATIVE_INITIAL_SAMPLES"
[[ -f "$TMP_ROOT/121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json" ]] || fail "MISSING_REBOUND_SNAPSHOT_RECEIPTS"

"$PYTHON" - "$SOURCE" "$RUNNER" "$RAW_ROOT" "$RECEIPT_ROOT" <<'PY' 2>"$STDERR" || fail "EXACT_CANARY_RUNNER_MATERIALIZATION_FAILED"
import ast, sys
from pathlib import Path

source_path, runner_path = Path(sys.argv[1]), Path(sys.argv[2])
raw_root, receipt_root = sys.argv[3], sys.argv[4]
text = source_path.read_text()
required = [
    'if len(sample_by_root)!=4:raise RuntimeError("R11 initial sample inventory differs")',
    'for row in receipt["snapshots"]:',
    'for _ in range(3):',
]
missing = [value for value in required if value not in text]
if missing:
    raise RuntimeError(f"executing continuation source differs: {missing}")
text = text.replace(required[0], 'if len(sample_by_root)<1:raise RuntimeError("R11 initial sample inventory is empty")', 1)
text = text.replace(required[1], 'for row in receipt["snapshots"][:1]:', 1)
text = text.replace(required[2], 'for _ in range(1):', 1)
text = text.replace('tree.root.visits-bv!=3 or tree.total_leaf_backup_count-bb!=3 or tree.root.visits!=4 or tree.total_leaf_backup_count!=4', 'tree.root.visits-bv!=1 or tree.total_leaf_backup_count-bb!=1', 1)

module = ast.parse(text)
insert_at = 0
if module.body and isinstance(module.body[0], ast.Expr) and isinstance(module.body[0].value, ast.Constant) and isinstance(module.body[0].value.value, str):
    insert_at = 1
while insert_at < len(module.body) and isinstance(module.body[insert_at], ast.ImportFrom) and module.body[insert_at].module == "__future__":
    insert_at += 1
module.body.insert(insert_at, ast.ImportFrom(module="foldbindrl.mcts.puct_packing_receipt_runtime", names=[ast.alias(name="PUCTPackingReceiptRuntime")], level=0))

main = next((n for n in module.body if isinstance(n, ast.FunctionDef) and n.name == "main"), None)
if main is None:
    raise RuntimeError("continuation main function is absent")
runtime_assign = ast.Assign(
    targets=[ast.Name(id="packing_receipt_runtime", ctx=ast.Store())],
    value=ast.Call(func=ast.Name(id="PUCTPackingReceiptRuntime", ctx=ast.Load()), args=[], keywords=[
        ast.keyword(arg="raw_evidence_root", value=ast.Constant(raw_root)),
        ast.keyword(arg="receipt_root", value=ast.Constant(receipt_root)),
    ]),
)
main.body.insert(0, runtime_assign)

patched_tree = 0
for node in ast.walk(main):
    if not isinstance(node, ast.For):
        continue
    new_body = []
    for statement in node.body:
        new_body.append(statement)
        if isinstance(statement, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "tree" for t in statement.targets):
            guard = ast.If(
                test=ast.UnaryOp(op=ast.Not(), operand=ast.Call(func=ast.Attribute(value=ast.Name(id="doc", ctx=ast.Load()), attr="get", ctx=ast.Load()), args=[ast.Constant("tree_id")], keywords=[])),
                body=[ast.Raise(exc=ast.Call(func=ast.Name(id="RuntimeError", ctx=ast.Load()), args=[ast.Constant("restored snapshot lacks immutable tree_id")], keywords=[]), cause=None)], orelse=[])
            bind_tree_id = ast.Assign(
                targets=[ast.Subscript(value=ast.Attribute(value=ast.Name(id="tree", ctx=ast.Load()), attr="task", ctx=ast.Load()), slice=ast.Constant("tree_id"), ctx=ast.Store())],
                value=ast.Call(func=ast.Name(id="str", ctx=ast.Load()), args=[ast.Subscript(value=ast.Name(id="doc", ctx=ast.Load()), slice=ast.Constant("tree_id"), ctx=ast.Load())], keywords=[]))
            bind_runtime = ast.Assign(targets=[ast.Attribute(value=ast.Name(id="tree", ctx=ast.Load()), attr="packing_receipt_runtime", ctx=ast.Store())], value=ast.Name(id="packing_receipt_runtime", ctx=ast.Load()))
            new_body.extend([guard, bind_tree_id, bind_runtime])
            patched_tree += 1
    node.body = new_body
if patched_tree != 1:
    raise RuntimeError(f"restored tree binding site count differs: {patched_tree}")

ast.fix_missing_locations(module)
runner_path.write_text(ast.unparse(module) + "\n")
ast.parse(runner_path.read_text())
PY

"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR" || fail "EXACT_CANARY_RUNNER_COMPILE_FAILED"

cat > "$TMP_ROOT/${STAGE}_execute_and_audit.py" <<'PY'
import json, os, subprocess, sys
from pathlib import Path
runner, receipt_root, result_path, stderr_path = map(Path, sys.argv[1:])
before = {p.name for p in receipt_root.glob("*.json")}
env = dict(os.environ); env["PYTHONPATH"] = str(Path(env["PROJECT"]) / "src"); env["CUDA_VISIBLE_DEVICES"] = env["PHYSICAL_GPU_ID"]
with stderr_path.open("a") as err:
    proc = subprocess.run([env["PYTHON"], str(runner)], env=env, stdout=subprocess.PIPE, stderr=err, text=True)
after = {p.name for p in receipt_root.glob("*.json")}
new = sorted(after-before); bindings=[]
for name in new:
    wrapper=json.loads((receipt_root/name).read_text()); receipt=wrapper.get("receipt",wrapper)
    keys=("physical_packing_fingerprint","root_id","tree_id","node_id")
    if all(str(receipt.get(k,"")) for k in keys): bindings.append({k:receipt[k] for k in keys})
status="PASS" if proc.returncode==0 and bindings else "FAIL"
result={"status":status,"contract":"stage121r3g-b-b-r6-r1-r2-exact-tier-a-continuation-receipt-canary-v1","diagnostic_run_rc":proc.returncode,"formal_receipt_delta":len(bindings),"receipt_bindings":bindings,"real_puct_search_executed":proc.returncode==0,"canary_tree_count":1,"canary_simulation_count":1,"production_puct_wired":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R7_AUDIT_REAL_PUCT_RECEIPT_AND_ENABLE_PRODUCTION_RUNTIME" if status=="PASS" else "121R3G_B_B_R6_R1_R3_REPAIR_EXACT_CONTINUATION_CANARY"}
result_path.write_text(json.dumps(result,sort_keys=True)); print(json.dumps(result,sort_keys=True))
raise SystemExit(0 if status=="PASS" else 151)
PY

export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$TMP_ROOT/${STAGE}_execute_and_audit.py" "$RUNNER" "$RECEIPT_ROOT" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 &
pid=$!
printf '%s\n' "$pid" > "$PID_FILE"

{
  printf 'STAGE_121R3G_B_B_R6_R1_R2_LAUNCH_STATUS=PASS\n'
  printf 'EXACT_EXECUTING_TIER_A_CONTINUATION_BOUND=true\n'
  printf 'CANARY_TREE_COUNT=1\n'
  printf 'CANARY_SIMULATION_COUNT=1\n'
  printf 'BACKGROUND_REAL_PUCT_RECEIPT_CANARY_LAUNCHED=true\n'
  printf 'PID=%s\n' "$pid"
  printf 'PID_FILE=%s\n' "$PID_FILE"
  printf 'NOHUP_LOG=%s\n' "$NOHUP_LOG"
  printf 'RESULT=%s\n' "$RESULT"
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
} | tee "$SUMMARY"
