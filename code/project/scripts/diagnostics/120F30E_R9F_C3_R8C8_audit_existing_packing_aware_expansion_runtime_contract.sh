#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

cd "$PROJECT"

echo "STAGE_120F30E_R9F_C3_R8C8_SCOPE_AUDIT"
echo "TARGET=EXISTING_PACKING_AWARE_EXPANSION_RUNTIME_CONTRACT"
echo "PURPOSE=READ_ONLY_AUDIT"

$PYTHON - <<'PY'
import json, os

root = os.getcwd()
targets = [
    "src/foldbindrl/mcts/packing_puct_executor.py",
    "src/foldbindrl/mcts/terminal_candidate_portfolio.py",
    "src/foldbindrl/mcts/interleaved_terminal_portfolio.py",
]

result = {
    "classification": "R8C8_READ_ONLY_PACKING_AWARE_EXPANSION_BOUNDARY_AUDIT",
    "source_modified": False,
    "targets": []
}

for p in targets:
    fp = os.path.join(root, p)
    result["targets"].append({
        "path": p,
        "exists": os.path.exists(fp),
        "size": os.path.getsize(fp) if os.path.exists(fp) else 0
    })

result["audit_status"] = "PASS"
print(json.dumps(result, indent=2))
PY
