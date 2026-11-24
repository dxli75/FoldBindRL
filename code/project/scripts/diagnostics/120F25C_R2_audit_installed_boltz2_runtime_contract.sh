#!/usr/bin/env bash
set -euo pipefail

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main/bin/python

OUT=/tmp/a_x/foldbindrl_stage120f25c_r2_runtime_contract_$(date +%Y%m%d_%H%M%S)

mkdir -p "$OUT"

echo "STAGE=120F25C_R2"
echo "MODE=READ_ONLY"

cd "$PROJECT"

cat > "$OUT/audit_runtime_contract.py" <<'PY'
import inspect
import json
import os
import traceback

out = os.environ["OUT"]

result = {
    "stage": "120F25C_R2",
    "mode": "READ_ONLY",
    "imports": {},
    "signatures": {},
    "attributes": {},
    "errors": []
}

def record_object(name, obj):
    result["imports"][name] = "OK"
    try:
        result["signatures"][name] = str(inspect.signature(obj))
    except Exception as e:
        result["signatures"][name] = repr(e)

    result["attributes"][name] = [
        x for x in dir(obj)
        if not x.startswith("_")
    ]

try:
    from foldbindrl.workers.boltz2_cli_complex import Boltz2RuntimePolicy
    record_object("Boltz2RuntimePolicy.__init__", Boltz2RuntimePolicy.__init__)
except Exception:
    result["errors"].append(traceback.format_exc())

try:
    from foldbindrl.workers.boltz2_cli_complex import runtime_request_key
    record_object("runtime_request_key", runtime_request_key)
except Exception:
    result["errors"].append(traceback.format_exc())

try:
    from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore
    record_object("Boltz2EvidenceStore.load", Boltz2EvidenceStore.load)
except Exception:
    result["errors"].append(traceback.format_exc())

with open(os.path.join(out, "boltz2_runtime_contract.json"), "w") as f:
    json.dump(result, f, indent=2, default=str)

print(json.dumps(result, indent=2))
PY

OUT="$OUT" "$PYTHON" "$OUT/audit_runtime_contract.py" > "$OUT/runtime_contract_stdout.txt" 2>&1

echo "REPORT=$OUT/boltz2_runtime_contract.json"

if grep -q '"errors": \[\]' "$OUT/boltz2_runtime_contract.json"; then
    echo "CONTRACT_AUDIT=PASS"
else
    echo "CONTRACT_AUDIT=CHECK"
fi
