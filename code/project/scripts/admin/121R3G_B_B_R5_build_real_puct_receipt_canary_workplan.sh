#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R5"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary_workplan.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_build_real_puct_receipt_canary_workplan.log"

mkdir -p "$TMP_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R5_STATUS=FAIL\n'
    printf 'RC=1517\n'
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

for required in \
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py" \
  "$PROJECT/src/foldbindrl/mcts/puct_packing_receipt_runtime.py" \
  "$PROJECT/src/foldbindrl/mcts/mandatory_packing_receipt_persistence.py"; do
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_RUNTIME:${required}"
done

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>"$STDERR" || fail "REAL_PUCT_CANARY_WORKPLAN_BUILD_FAILED"
import ast
import hashlib
import inspect
import json
import sys
from pathlib import Path

project = Path(sys.argv[1])
result_path = Path(sys.argv[2])

from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree

signature = inspect.signature(PackingPUCTTree.__init__)
if "packing_receipt_runtime" not in signature.parameters:
    raise RuntimeError("live PackingPUCTTree lacks mandatory receipt runtime hook")

executor = project / "src/foldbindrl/mcts/packing_puct_executor.py"
source = executor.read_text()
required_fragments = (
    "self.packing_receipt_runtime = packing_receipt_runtime",
    "commit_feasible_child(",
    "request=packing_request",
    "decision=packing_decision",
)
missing = [value for value in required_fragments if value not in source]
if missing:
    raise RuntimeError(f"live PUCT hook is incomplete: {missing}")

diagnostics = project / "scripts/diagnostics"
candidates = []
for path in sorted(diagnostics.glob("*.py")):
    text = path.read_text(errors="replace")
    if "PackingPUCTTree" not in text:
        continue
    try:
        module = ast.parse(text)
    except SyntaxError:
        continue
    calls = []
    for node in ast.walk(module):
        if not isinstance(node, ast.Call):
            continue
        name = ""
        if isinstance(node.func, ast.Name):
            name = node.func.id
        elif isinstance(node.func, ast.Attribute):
            name = node.func.attr
        if name == "PackingPUCTTree":
            calls.append({
                "line": node.lineno,
                "keywords": sorted(k.arg for k in node.keywords if k.arg),
            })
    if not calls:
        continue
    markers = {
        "packing_provider": "packing_provider" in text,
        "static_geometry": "static_geometry" in text,
        "checkpoint": "checkpoint" in text.lower(),
        "model_input": "model_input" in text.lower() or "inference_sample" in text,
        "snapshot": "snapshot" in text.lower(),
        "gpu": "cuda" in text.lower() or "gpu" in text.lower(),
    }
    score = sum(markers.values())
    candidates.append({
        "path": str(path),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "constructor_calls": calls,
        "markers": markers,
        "score": score,
    })

eligible = [row for row in candidates if row["markers"]["packing_provider"] and row["markers"]["static_geometry"]]
if not eligible:
    raise RuntimeError("no existing real on-demand PUCT diagnostic entrypoint is resolvable")
eligible.sort(key=lambda row: (-row["score"], row["path"]))
selected = eligible[0]

raw_root = project / "cache/on_demand_raw_packing_evidence"
raw_count = len(list(raw_root.glob("*.json")))
if raw_count < 4:
    raise RuntimeError("raw packing evidence inventory is below the R3 canary authority")

receipt_root = project / "cache/puct_formal_packing_receipts"
workplan = {
    "contract": "stage121r3g-b-b-r5-real-puct-receipt-canary-workplan-v1",
    "status": "PASS",
    "puct_constructor_signature": str(signature),
    "receipt_hook_verified": True,
    "selected_existing_entrypoint": selected,
    "eligible_entrypoint_count": len(eligible),
    "raw_evidence_root": str(raw_root),
    "raw_evidence_count": raw_count,
    "formal_receipt_root": str(receipt_root),
    "canary_tree_count": 1,
    "canary_simulation_limit": 1,
    "require_new_feasible_child": True,
    "require_formal_receipt_delta": 1,
    "require_physical_fingerprint_roundtrip": True,
    "require_root_tree_node_binding": True,
    "fail_if_no_feasible_child": True,
    "real_puct_search_executed": False,
    "production_puct_wired": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R6_EXECUTE_REAL_PUCT_MANDATORY_RECEIPT_CANARY",
}
canonical = json.dumps(workplan, sort_keys=True, separators=(",", ":"))
workplan["workplan_sha256"] = hashlib.sha256(canonical.encode()).hexdigest()
result_path.write_text(json.dumps(workplan, sort_keys=True))
print(json.dumps(workplan, sort_keys=True))
PY

{
  printf 'STAGE_121R3G_B_B_R5_STATUS=PASS\n'
  printf 'REAL_PUCT_RECEIPT_CANARY_WORKPLAN_READY=true\n'
  printf 'LIVE_PUCT_RECEIPT_HOOK_VERIFIED=true\n'
  printf 'EXISTING_REAL_PUCT_ENTRYPOINT_RESOLVED=true\n'
  printf 'CANARY_TREE_COUNT=1\n'
  printf 'CANARY_SIMULATION_LIMIT=1\n'
  printf 'FORMAL_RECEIPT_DELTA_REQUIRED=1\n'
  printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'NEXT_STAGE=121R3G_B_B_R6_EXECUTE_REAL_PUCT_MANDATORY_RECEIPT_CANARY\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"
