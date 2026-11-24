#!/usr/bin/env bash
set -euo pipefail

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python
OUT=/tmp/a_x/foldbindrl_stage120f25c_r3_runtime_contract_$(date +%Y%m%d_%H%M%S)
REPORT="$OUT/boltz2_runtime_contract.json"
STDOUT="$OUT/runtime_contract_stdout.txt"

mkdir -p "$OUT"
cd "$PROJECT"

if [[ ! -x "$PYTHON" ]]; then
  echo "STAGE_120F25C_R3_STATUS=FAIL"
  echo "FAIL_REASON=EXPECTED_MAIN_V2_PYTHON_NOT_EXECUTABLE"
  echo "PYTHON=$PYTHON"
  exit 2
fi

export PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}"

OUT="$OUT" PROJECT="$PROJECT" PYTHON_BIN="$PYTHON" "$PYTHON" - <<'PY' >"$STDOUT" 2>&1
import inspect
import json
import os
import sys
import traceback
from pathlib import Path

out = Path(os.environ["OUT"])
project = Path(os.environ["PROJECT"]).resolve()
python_bin = Path(os.environ["PYTHON_BIN"]).resolve()

result = {
    "stage": "120F25C_R3",
    "mode": "READ_ONLY",
    "project": str(project),
    "python_requested": str(python_bin),
    "python_runtime": str(Path(sys.executable).resolve()),
    "module": {},
    "objects": {},
    "checks": {},
    "errors": [],
}

required_policy_parameters = [
    "provider_id",
    "model_version",
    "installed_boltz_version",
    "base_config_fingerprint",
    "recycling_steps",
    "sampling_steps",
    "diffusion_samples",
    "offline_asset_fingerprint",
    "mols_archive_sha256",
    "structure_checkpoint_sha256",
    "affinity_checkpoint_sha256",
    "mols_inventory_sha256",
]

try:
    import foldbindrl.workers.boltz2_cli_complex as mod

    result["module"]["file"] = str(Path(mod.__file__).resolve())
    result["module"]["name"] = mod.__name__

    from foldbindrl.workers.boltz2_cli_complex import (
        Boltz2RuntimePolicy,
        runtime_request_key,
        Boltz2EvidenceStore,
    )

    policy_sig = inspect.signature(Boltz2RuntimePolicy)
    runtime_key_sig = inspect.signature(runtime_request_key)
    evidence_load_sig = inspect.signature(Boltz2EvidenceStore.load)

    result["objects"]["Boltz2RuntimePolicy"] = {
        "signature": str(policy_sig),
        "parameters": list(policy_sig.parameters),
    }
    result["objects"]["runtime_request_key"] = {
        "signature": str(runtime_key_sig),
    }
    result["objects"]["Boltz2EvidenceStore.load"] = {
        "signature": str(evidence_load_sig),
    }

    policy_params = set(policy_sig.parameters)
    missing = [p for p in required_policy_parameters if p not in policy_params]

    result["checks"]["python_runtime_matches_requested"] = (
        Path(sys.executable).resolve() == python_bin
    )
    result["checks"]["module_under_project_src"] = str(Path(mod.__file__).resolve()).startswith(
        str((project / "src").resolve()) + os.sep
    )
    result["checks"]["required_runtime_policy_parameters_present"] = not missing
    result["checks"]["missing_runtime_policy_parameters"] = missing
    result["checks"]["runtime_request_key_callable"] = callable(runtime_request_key)
    result["checks"]["evidence_store_load_callable"] = callable(Boltz2EvidenceStore.load)

except Exception:
    result["errors"].append(traceback.format_exc())

checks = result["checks"]
result["pass"] = (
    not result["errors"]
    and checks.get("python_runtime_matches_requested") is True
    and checks.get("module_under_project_src") is True
    and checks.get("required_runtime_policy_parameters_present") is True
    and checks.get("runtime_request_key_callable") is True
    and checks.get("evidence_store_load_callable") is True
)

with (out / "boltz2_runtime_contract.json").open("w", encoding="utf-8") as f:
    json.dump(result, f, indent=2, sort_keys=True)

print(json.dumps(result, indent=2, sort_keys=True))
PY

if [[ ! -s "$REPORT" ]]; then
  echo "STAGE_120F25C_R3_STATUS=FAIL"
  echo "FAIL_REASON=REPORT_NOT_WRITTEN"
  echo "STDOUT=$STDOUT"
  exit 3
fi

readarray -t SUMMARY < <("$PYTHON" - "$REPORT" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding="utf-8"))
checks = d.get("checks", {})
print("PASS=" + ("true" if d.get("pass") else "false"))
print("ERROR_COUNT=" + str(len(d.get("errors", []))))
print("PYTHON_RUNTIME_MATCH=" + str(bool(checks.get("python_runtime_matches_requested"))).lower())
print("MODULE_UNDER_PROJECT_SRC=" + str(bool(checks.get("module_under_project_src"))).lower())
print("REQUIRED_POLICY_PARAMETERS_PRESENT=" + str(bool(checks.get("required_runtime_policy_parameters_present"))).lower())
print("MISSING_POLICY_PARAMETERS=" + json.dumps(checks.get("missing_runtime_policy_parameters", []), separators=(",", ":")))
print("MODULE_FILE=" + str(d.get("module", {}).get("file", "")))
print("POLICY_SIGNATURE=" + str(d.get("objects", {}).get("Boltz2RuntimePolicy", {}).get("signature", "")))
PY
)

PASS=false
for line in "${SUMMARY[@]}"; do
  echo "$line"
  [[ "$line" == "PASS=true" ]] && PASS=true
done

echo "REPORT=$REPORT"
echo "DETAIL_LOG=$STDOUT"
echo "PYTHON=$PYTHON"

if [[ "$PASS" == true ]]; then
  echo "STAGE_120F25C_R3_STATUS=PASS"
  echo "INSTALLED_BOLTZ2_RUNTIME_CONTRACT_VERIFIED=true"
  echo "GPU_REQUIRED=false"
  echo "BOLTZ2_STARTED=false"
  echo "SOURCE_CODE_MODIFIED=false"
  echo "NEXT=120F26A_AUDIT_COMPLEX_INTERFACE_TERMINAL_EVALUATION_CONTRACTS"
  exit 0
fi

echo "STAGE_120F25C_R3_STATUS=FAIL"
echo "INSTALLED_BOLTZ2_RUNTIME_CONTRACT_VERIFIED=false"
echo "GPU_REQUIRED=false"
echo "BOLTZ2_STARTED=false"
echo "SOURCE_CODE_MODIFIED=false"
echo "NEXT=STOP_AND_REVIEW_REPORT"
exit 4
