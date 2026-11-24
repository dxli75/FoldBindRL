#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6"
WORKPLAN="$TMP_ROOT/121R3G_B_B_R5_real_puct_receipt_canary_workplan.json"
RUNNER="$TMP_ROOT/${STAGE}_real_puct_receipt_runner.py"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_launch_real_puct_mandatory_receipt_canary.log"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"
RAW_ROOT="$PROJECT/cache/on_demand_raw_packing_evidence"

mkdir -p "$TMP_ROOT" "$RECEIPT_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_LAUNCH_STATUS=FAIL\n'
    printf 'RC=1518\n'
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

[[ -f "$WORKPLAN" ]] || fail "MISSING_R5_WORKPLAN"
[[ -f "$PROJECT/src/foldbindrl/mcts/puct_packing_receipt_runtime.py" ]] || fail "MISSING_RECEIPT_RUNTIME"

"$PYTHON" - "$WORKPLAN" "$RUNNER" "$RAW_ROOT" "$RECEIPT_ROOT" <<'PY' 2>"$STDERR" || fail "REAL_PUCT_RUNNER_MATERIALIZATION_FAILED"
import ast, json, sys
from pathlib import Path

workplan_path, runner_path = Path(sys.argv[1]), Path(sys.argv[2])
raw_root, receipt_root = sys.argv[3], sys.argv[4]
workplan = json.loads(workplan_path.read_text())
if workplan.get("status") != "PASS":
    raise RuntimeError("R5 workplan is not PASS")
source_path = Path(workplan["selected_existing_entrypoint"]["path"])
expected_sha = workplan["selected_existing_entrypoint"]["sha256"]
import hashlib
if hashlib.sha256(source_path.read_bytes()).hexdigest() != expected_sha:
    raise RuntimeError("selected diagnostic entrypoint changed after R5")
source = source_path.read_text()
module = ast.parse(source)

insert_at = 0
if module.body and isinstance(module.body[0], ast.Expr) and isinstance(module.body[0].value, ast.Constant) and isinstance(module.body[0].value.value, str):
    insert_at = 1
while insert_at < len(module.body) and isinstance(module.body[insert_at], ast.ImportFrom) and module.body[insert_at].module == "__future__":
    insert_at += 1
module.body.insert(insert_at, ast.ImportFrom(module="foldbindrl.mcts.puct_packing_receipt_runtime", names=[ast.alias(name="PUCTPackingReceiptRuntime")], level=0))

patched = 0
for node in ast.walk(module):
    if not isinstance(node, ast.Call):
        continue
    name = node.func.id if isinstance(node.func, ast.Name) else node.func.attr if isinstance(node.func, ast.Attribute) else ""
    if name != "PackingPUCTTree":
        continue
    if any(k.arg == "packing_receipt_runtime" for k in node.keywords):
        continue
    runtime_call = ast.Call(
        func=ast.Name(id="PUCTPackingReceiptRuntime", ctx=ast.Load()),
        args=[], keywords=[
            ast.keyword(arg="raw_evidence_root", value=ast.Constant(raw_root)),
            ast.keyword(arg="receipt_root", value=ast.Constant(receipt_root)),
        ],
    )
    node.keywords.append(ast.keyword(arg="packing_receipt_runtime", value=runtime_call))
    patched += 1
if patched < 1:
    raise RuntimeError("no PackingPUCTTree constructor was patched")

ast.fix_missing_locations(module)
runner_path.write_text(ast.unparse(module) + "\n")
ast.parse(runner_path.read_text())
PY

"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR" || fail "MATERIALIZED_RUNNER_COMPILE_FAILED"

cat > "$TMP_ROOT/${STAGE}_execute_and_audit.sh" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
before_file="$TMP_ROOT/121R3G_B_B_R6.receipts.before"
after_file="$TMP_ROOT/121R3G_B_B_R6.receipts.after"
find "$RECEIPT_ROOT" -maxdepth 1 -type f -name '*.json' -printf '%f\n' 2>/dev/null | sort > "$before_file"
PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" >>"$NOHUP_LOG" 2>>"$STDERR"
run_rc=$?
find "$RECEIPT_ROOT" -maxdepth 1 -type f -name '*.json' -printf '%f\n' 2>/dev/null | sort > "$after_file"
PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$before_file" "$after_file" "$RECEIPT_ROOT" "$RESULT" "$run_rc" <<'PY'
import json, sys
from pathlib import Path
before_path, after_path, root, result_path, run_rc = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), int(sys.argv[5])
before = set(before_path.read_text().splitlines())
after = set(after_path.read_text().splitlines())
new = sorted(after - before)
records = []
for name in new:
    wrapper = json.loads((root / name).read_text())
    receipt = wrapper.get("receipt", wrapper)
    required = ("physical_packing_fingerprint", "root_id", "tree_id", "node_id")
    if any(not str(receipt.get(key, "")) for key in required):
        raise RuntimeError(f"formal receipt binding is incomplete: {name}")
    records.append({key: receipt[key] for key in required})
status = "PASS" if run_rc == 0 and len(records) >= 1 else "FAIL"
result = {"status":status,"contract":"stage121r3g-b-b-r6-real-puct-mandatory-receipt-canary-v1","diagnostic_run_rc":run_rc,"formal_receipt_delta":len(records),"receipt_bindings":records,"real_puct_search_executed":run_rc == 0,"production_puct_wired":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R7_AUDIT_REAL_PUCT_RECEIPT_AND_ENABLE_PRODUCTION_RUNTIME" if status == "PASS" else "121R3G_B_B_R6_R1_REPAIR_REAL_PUCT_CANARY"}
result_path.write_text(json.dumps(result, sort_keys=True))
print(json.dumps(result, sort_keys=True))
raise SystemExit(0 if status == "PASS" else 151)
PY
audit_rc=$?
if [[ "$audit_rc" -eq 0 ]]; then
  {
    printf 'STAGE_121R3G_B_B_R6_STATUS=PASS\n'
    printf 'REAL_PUCT_MANDATORY_RECEIPT_CANARY_COMPLETE=true\n'
    printf 'FORMAL_RECEIPT_DELTA_AT_LEAST_ONE=true\n'
    printf 'ROOT_TREE_NODE_BINDING_VERIFIED=true\n'
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'NEXT_STAGE=121R3G_B_B_R7_AUDIT_REAL_PUCT_RECEIPT_AND_ENABLE_PRODUCTION_RUNTIME\n'
  } > "$SUMMARY"
else
  {
    printf 'STAGE_121R3G_B_B_R6_STATUS=FAIL\n'
    printf 'RC=1518\n'
    printf 'REASON=REAL_PUCT_OR_FORMAL_RECEIPT_AUDIT_FAILED\n'
    printf 'DIAGNOSTIC_RUN_RC=%s\n' "$run_rc"
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
  } > "$SUMMARY"
fi
exit "$audit_rc"
SH
chmod 750 "$TMP_ROOT/${STAGE}_execute_and_audit.sh"

export PROJECT PYTHON TMP_ROOT RUNNER NOHUP_LOG STDERR RECEIPT_ROOT RESULT SUMMARY
nohup bash "$TMP_ROOT/${STAGE}_execute_and_audit.sh" >>"$NOHUP_LOG" 2>&1 &
pid=$!
printf '%s\n' "$pid" > "$PID_FILE"

{
  printf 'STAGE_121R3G_B_B_R6_LAUNCH_STATUS=PASS\n'
  printf 'BACKGROUND_REAL_PUCT_RECEIPT_CANARY_LAUNCHED=true\n'
  printf 'PID=%s\n' "$pid"
  printf 'PID_FILE=%s\n' "$PID_FILE"
  printf 'NOHUP_LOG=%s\n' "$NOHUP_LOG"
  printf 'RUN_SUMMARY=%s\n' "$SUMMARY"
  printf 'REAL_PUCT_SEARCH_EXECUTED=pending\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
} | tee "$SUMMARY"
