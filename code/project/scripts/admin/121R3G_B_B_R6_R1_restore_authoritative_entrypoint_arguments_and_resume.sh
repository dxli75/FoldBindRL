#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6_R1"
WORKPLAN="$TMP_ROOT/121R3G_B_B_R5_real_puct_receipt_canary_workplan.json"
RUNNER="$TMP_ROOT/121R3G_B_B_R6_real_puct_receipt_runner.py"
ARGS_JSON="$TMP_ROOT/${STAGE}_authoritative_arguments.json"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary.json"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
STDERR="$TMP_ROOT/${STAGE}.stderr"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
LOG="$TMP_ROOT/${STAGE}_restore_authoritative_entrypoint_arguments_and_resume.log"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"

mkdir -p "$TMP_ROOT" "$RECEIPT_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_R1_LAUNCH_STATUS=FAIL\n'
    printf 'RC=15181\n'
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
[[ -f "$RUNNER" ]] || fail "MISSING_R6_MATERIALIZED_RUNNER"

"$PYTHON" - "$PROJECT" "$WORKPLAN" "$ARGS_JSON" "$TMP_ROOT/${STAGE}_runner_output.json" <<'PY' 2>"$STDERR" || fail "AUTHORITATIVE_ARGUMENT_RESOLUTION_FAILED"
import json, os, re, shlex, sys
from pathlib import Path

project, workplan_path, result_path, output_path = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4]
workplan = json.loads(workplan_path.read_text())
entry = Path(workplan["selected_existing_entrypoint"]["path"])
basename = entry.name
required = ["--project","--source","--queryable","--verified","--mask","--field","--scaffold","--receptor","--index","--audit","--checkpoint","--output","--native_feature"]

def assignments(text):
    values = {"PROJECT":str(project), "PYTHON":os.environ.get("PYTHON", "python")}
    pattern = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*)=(?:"([^"]*)"|\'([^\']*)\'|([^\s#]+))\s*$', re.M)
    for _ in range(4):
        changed = False
        for match in pattern.finditer(text):
            key = match.group(1); raw = next((x for x in match.groups()[1:] if x is not None), "")
            raw = re.sub(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}', lambda m: values.get(m.group(1), m.group(0)), raw)
            raw = re.sub(r'\$([A-Za-z_][A-Za-z0-9_]*)', lambda m: values.get(m.group(1), m.group(0)), raw)
            default = re.fullmatch(r'\$\{[A-Za-z_][A-Za-z0-9_]*:-([^}]*)\}', raw)
            if default: raw = default.group(1)
            if values.get(key) != raw:
                values[key] = raw; changed = True
        if not changed: break
    return values

resolved = []
for script in sorted((project / "scripts/admin").glob("*.sh")):
    text = script.read_text(errors="replace")
    if basename not in text:
        continue
    joined = re.sub(r'\\\s*\n\s*', ' ', text)
    vals = assignments(text)
    for line in joined.splitlines():
        if basename not in line or not all(flag in line for flag in required):
            continue
        expanded = re.sub(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}', lambda m: vals.get(m.group(1), m.group(0)), line)
        expanded = re.sub(r'\$([A-Za-z_][A-Za-z0-9_]*)', lambda m: vals.get(m.group(1), m.group(0)), expanded)
        try: tokens = shlex.split(expanded)
        except ValueError: continue
        args = {}
        for i, token in enumerate(tokens[:-1]):
            if token in required:
                args[token] = tokens[i+1]
        if all(flag in args for flag in required):
            args["--project"] = str(project)
            args["--output"] = output_path
            if all(Path(value).exists() for flag, value in args.items() if flag not in ("--output",)):
                resolved.append({"authority_script":str(script), "arguments":args})
if not resolved:
    raise RuntimeError("no complete existing invocation with resolvable input paths was found")
resolved.sort(key=lambda row: row["authority_script"])
chosen = resolved[-1]
result = {"status":"PASS","contract":"stage121r3g-b-b-r6-r1-authoritative-entrypoint-arguments-v1",**chosen,"candidate_invocation_count":len(resolved)}
result_path.write_text(json.dumps(result, sort_keys=True))
print(json.dumps(result, sort_keys=True))
PY

cat > "$TMP_ROOT/${STAGE}_execute_and_audit.py" <<'PY'
import json, os, subprocess, sys
from pathlib import Path
args_doc, runner, receipt_root, result_path, stderr_path = map(Path, sys.argv[1:])
doc = json.loads(args_doc.read_text())
before = {p.name for p in receipt_root.glob("*.json")}
argv = [os.environ["PYTHON"], str(runner)]
for key, value in doc["arguments"].items():
    argv += [key, value]
env = dict(os.environ); env["PYTHONPATH"] = str(Path(os.environ["PROJECT"]) / "src")
with stderr_path.open("a") as err:
    proc = subprocess.run(argv, env=env, stdout=subprocess.PIPE, stderr=err, text=True)
after = {p.name for p in receipt_root.glob("*.json")}
new = sorted(after - before)
bindings = []
for name in new:
    wrapper = json.loads((receipt_root / name).read_text())
    receipt = wrapper.get("receipt", wrapper)
    required = ("physical_packing_fingerprint","root_id","tree_id","node_id")
    if all(str(receipt.get(k,"")) for k in required):
        bindings.append({k:receipt[k] for k in required})
status = "PASS" if proc.returncode == 0 and bindings else "FAIL"
result = {"status":status,"contract":"stage121r3g-b-b-r6-r1-real-puct-receipt-canary-v1","diagnostic_run_rc":proc.returncode,"formal_receipt_delta":len(bindings),"receipt_bindings":bindings,"real_puct_search_executed":proc.returncode == 0,"production_puct_wired":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R7_AUDIT_REAL_PUCT_RECEIPT_AND_ENABLE_PRODUCTION_RUNTIME" if status == "PASS" else "121R3G_B_B_R6_R2_BIND_EXECUTING_SIMULATION_ENTRYPOINT"}
result_path.write_text(json.dumps(result, sort_keys=True))
print(json.dumps(result, sort_keys=True))
raise SystemExit(0 if status == "PASS" else 151)
PY

export PROJECT PYTHON
nohup "$PYTHON" "$TMP_ROOT/${STAGE}_execute_and_audit.py" "$ARGS_JSON" "$RUNNER" "$RECEIPT_ROOT" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 &
pid=$!
printf '%s\n' "$pid" > "$PID_FILE"

{
  printf 'STAGE_121R3G_B_B_R6_R1_LAUNCH_STATUS=PASS\n'
  printf 'AUTHORITATIVE_ENTRYPOINT_ARGUMENTS_RESOLVED=true\n'
  printf 'BACKGROUND_REAL_PUCT_RECEIPT_CANARY_RELAUNCHED=true\n'
  printf 'PID=%s\n' "$pid"
  printf 'PID_FILE=%s\n' "$PID_FILE"
  printf 'NOHUP_LOG=%s\n' "$NOHUP_LOG"
  printf 'RUN_RESULT=%s\n' "$RESULT"
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
} | tee "$SUMMARY"
