#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6_R1_R1"
WORKPLAN="$TMP_ROOT/121R3G_B_B_R5_real_puct_receipt_canary_workplan.json"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_argument_resolution_audit.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_audit_authoritative_argument_resolution.log"

mkdir -p "$TMP_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_R1_R1_STATUS=FAIL\n'
    printf 'RC=151811\n'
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

"$PYTHON" - "$PROJECT" "$WORKPLAN" "$RESULT" <<'PY' 2>"$STDERR" || fail "ARGUMENT_RESOLUTION_AUDIT_FAILED"
import argparse, ast, json, re, sys
from pathlib import Path

project, workplan_path, result_path = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
workplan = json.loads(workplan_path.read_text())
entry = Path(workplan["selected_existing_entrypoint"]["path"])
basename = entry.name
required = ["project","source","queryable","verified","mask","field","scaffold","receptor","index","audit","checkpoint","output","native_feature"]

module = ast.parse(entry.read_text())
parser_records = []
for node in ast.walk(module):
    if not isinstance(node, ast.Call) or not isinstance(node.func, ast.Attribute) or node.func.attr != "add_argument":
        continue
    flags = [a.value for a in node.args if isinstance(a, ast.Constant) and isinstance(a.value, str)]
    if not flags:
        continue
    parser_records.append({"flags":flags,"line":node.lineno,"required":any(k.arg == "required" and isinstance(k.value, ast.Constant) and k.value.value is True for k in node.keywords)})

references = []
for script in sorted((project / "scripts/admin").glob("*.sh")):
    lines = script.read_text(errors="replace").splitlines()
    hits = [i for i, line in enumerate(lines) if basename in line]
    for hit in hits:
        start, end = max(0, hit-35), min(len(lines), hit+55)
        block = "\n".join(lines[start:end])
        option_expressions = {}
        joined = re.sub(r'\\\s*\n\s*', ' ', block)
        for name in required:
            match = re.search(r'--' + re.escape(name) + r'(?:=|\s+)("[^"]*"|\'[^\']*\'|[^\s]+)', joined)
            if match:
                option_expressions[name] = match.group(1)
        assignments = []
        for number, line in enumerate(lines[:end], 1):
            match = re.match(r'^\s*(?:local\s+|export\s+|readonly\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$', line)
            if match:
                assignments.append({"line":number,"name":match.group(1),"expression":match.group(2).strip()})
        references.append({"script":str(script),"hit_line":hit+1,"option_expressions":option_expressions,"assignment_tail":assignments[-80:],"context":block})

cache_hints = {}
patterns = {
    "source":["cache/generation4_*","cache/production_mcts_workplans/*.json"],
    "queryable":["cache/generation4_queryable_mcts_contexts/*.json"],
    "verified":["cache/rotamer_verified_contexts/*.json"],
    "mask":["cache/*design*mask*/*.json"],
    "field":["cache/*interaction*field*/*.json"],
    "index":["cache/**/*index*.json","runs/data_processing/**/*.csv"],
    "audit":["/tmp/a_x/*audit*.json"],
    "checkpoint":["checkpoints/mcts_policy_value/*.pt"],
    "native_feature":["cache/generation4_packing_policy_features/*.json","cache/generation4_policy_value_model_inputs/*.json"],
}
for name, globs in patterns.items():
    values = []
    for pattern in globs:
        root = Path("/") if pattern.startswith("/") else project
        local_pattern = pattern.lstrip("/") if pattern.startswith("/") else pattern
        values.extend(str(p) for p in root.glob(local_pattern) if p.is_file())
    cache_hints[name] = sorted(set(values))[-30:]

if not references:
    status, reason = "FAIL", "selected entrypoint has no admin-script invocation reference"
else:
    status, reason = "PASS", None
result = {"status":status,"contract":"stage121r3g-b-b-r6-r1-r1-argument-resolution-audit-v1","selected_entrypoint":str(entry),"argparse_records":parser_records,"admin_reference_count":len(references),"admin_references":references,"cache_hints":cache_hints,"real_puct_search_executed":False,"production_puct_wired":False,"model_and_checkpoint_changed":False,"training_resumed":False,"reason":reason,"next_stage":"121R3G_B_B_R6_R1_R2_MATERIALIZE_EXACT_AUTHORITATIVE_INVOCATION"}
result_path.write_text(json.dumps(result, sort_keys=True))
print(json.dumps({k:v for k,v in result.items() if k not in ("admin_references","cache_hints","argparse_records")}, sort_keys=True))
if status != "PASS": raise SystemExit(1)
PY

{
  printf 'STAGE_121R3G_B_B_R6_R1_R1_STATUS=PASS\n'
  printf 'AUTHORITATIVE_ARGUMENT_RESOLUTION_AUDIT_COMPLETE=true\n'
  printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'NEXT_STAGE=121R3G_B_B_R6_R1_R2_MATERIALIZE_EXACT_AUTHORITATIVE_INVOCATION\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"
