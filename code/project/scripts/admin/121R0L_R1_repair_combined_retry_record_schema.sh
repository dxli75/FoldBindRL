#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0L_R1 -- normalize R0I/R0K combined record field access through
# broader_dynamic_evidence, then re-run the read-only R0L classifier.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
ADMIN="$PROJECT/scripts/admin/121R0L_classify_stratified_calibration_and_adaptive_query_readiness.sh"
R0I_RESULT="${R0I_RESULT:-$OUT_ROOT/121R0I_tier_a_broader_retry_shadow_canary.json}"
R0K_RESULT="${R0K_RESULT:-$OUT_ROOT/121R0K_stratified_broader_retry_shadow_calibration.json}"
R0L_RESULT="$OUT_ROOT/121R0L_stratified_calibration_and_adaptive_query_readiness.json"
R0L_SUMMARY="$OUT_ROOT/121R0L_SUMMARY.txt"
SUMMARY="$OUT_ROOT/121R0L_R1_SUMMARY.txt"
LOG="$OUT_ROOT/121R0L_R1_repair_combined_retry_record_schema.log"
REPORT="$OUT_ROOT/foldbindrl_stage121r0l_r1_$(date -u +%Y%m%dT%H%M%SZ)_$$"
BACKUP="$REPORT/121R0L_classify_stratified_calibration_and_adaptive_query_readiness.sh.before"

mkdir -p "$OUT_ROOT" "$REPORT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0L_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "ROLLBACK_APPLIED=${ROLLBACK_APPLIED:-false}"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$ADMIN" || fail 121 "STAGE_R0L_ADMIN_MISSING"
test -f "$R0I_RESULT" || fail 121 "R0I_RESULT_MISSING"
test -f "$R0K_RESULT" || fail 121 "R0K_RESULT_MISSING"

"$PYTHON" - "$R0I_RESULT" "$R0K_RESULT" <<'PY' >>"$LOG" 2>&1
import json
import sys

for path, expected in ((sys.argv[1], 9), (sys.argv[2], 24)):
    with open(path, encoding="utf-8") as handle:
        value = json.load(handle)
    records = value.get("records")
    if not isinstance(records, list) or len(records) != expected:
        raise RuntimeError(f"retry record inventory differs: {path}")
    for record in records:
        dynamic = record.get("broader_dynamic_evidence")
        if not isinstance(dynamic, dict):
            raise RuntimeError(f"broader dynamic evidence missing: {path}")
        if not isinstance(dynamic.get("context_id"), str):
            raise RuntimeError(f"dynamic context identity missing: {path}")
        if not isinstance(dynamic.get("target_amino_acid"), str):
            raise RuntimeError(f"dynamic amino-acid identity missing: {path}")
print("COMBINED_RETRY_DYNAMIC_IDENTITY_PREFLIGHT=PASS")
PY
PREFLIGHT_RC=$?
test "$PREFLIGHT_RC" -eq 0 || fail 121 "COMBINED_RECORD_SCHEMA_PREFLIGHT_FAILED"

cp -p "$ADMIN" "$BACKUP" || fail 121 "ADMIN_BACKUP_FAILED"

"$PYTHON" - "$ADMIN" <<'PY' >>"$LOG" 2>&1
import sys
from pathlib import Path

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
replacements = (
    (
        'str(item["context_id"]) for item in all_records if rescued(item)',
        'str(item["broader_dynamic_evidence"]["context_id"]) '
        'for item in all_records if rescued(item)',
    ),
    (
        'str(item["target_amino_acid"]) for item in all_records if rescued(item)',
        'str(item["broader_dynamic_evidence"]["target_amino_acid"]) '
        'for item in all_records if rescued(item)',
    ),
)
for old, new in replacements:
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"R0L combined-schema patch anchor differs: {old!r}:{count}")
    source = source.replace(old, new, 1)
path.write_text(source, encoding="utf-8")
print("POSITIVE_CONTEXT_IDENTITY_PATH_REPAIRED=true")
print("POSITIVE_AMINO_ACID_IDENTITY_PATH_REPAIRED=true")
PY
PATCH_RC=$?
if test "$PATCH_RC" -ne 0; then
  cp -p "$BACKUP" "$ADMIN"
  ROLLBACK_APPLIED=true fail 121 "COMBINED_RECORD_SCHEMA_PATCH_FAILED"
fi

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$ADMIN" >>"$LOG" 2>&1
R0L_RC=$?
if test "$R0L_RC" -ne 0; then
  cp -p "$BACKUP" "$ADMIN"
  ROLLBACK_APPLIED=true fail 121 "REPAIRED_R0L_EXECUTION_FAILED"
fi

"$PYTHON" - "$R0L_RESULT" "$R0L_SUMMARY" <<'PY' >>"$LOG" 2>&1
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS":
    raise RuntimeError("repaired R0L result is not PASS")
if value.get("combined_request_count") != 33:
    raise RuntimeError("combined request count differs")
if value.get("combined_rescued_feasible_count") != 2:
    raise RuntimeError("combined rescue count differs")
if value.get("adaptive_two_tier_query_contract_ready") is not True:
    raise RuntimeError("adaptive query contract readiness differs")
if value.get("adaptive_runtime_implementation_ready") is not False:
    raise RuntimeError("adaptive runtime was prematurely enabled")
if value.get("model_feature_wiring_ready") is not False:
    raise RuntimeError("model feature wiring was prematurely enabled")
with open(sys.argv[2], encoding="utf-8") as handle:
    summary = handle.read()
if "STAGE_121R0L_STATUS=PASS" not in summary:
    raise RuntimeError("repaired R0L summary is not PASS")
print("REPAIRED_R0L_RESULT=PASS")
PY
VERIFY_RC=$?
if test "$VERIFY_RC" -ne 0; then
  cp -p "$BACKUP" "$ADMIN"
  ROLLBACK_APPLIED=true fail 121 "REPAIRED_R0L_RESULT_VERIFICATION_FAILED"
fi

"$PYTHON" - "$R0L_RESULT" "$PREFLIGHT_RC" "$PATCH_RC" "$R0L_RC" "$VERIFY_RC" \
  >"$SUMMARY" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
print("STAGE_121R0L_R1_STATUS=PASS")
print("COMBINED_RETRY_RECORD_SCHEMA_REPAIRED=true")
print("POSITIVE_CONTEXT_IDENTITY_PATH_REPAIRED=true")
print("POSITIVE_AMINO_ACID_IDENTITY_PATH_REPAIRED=true")
print("STAGE_121R0L_STATUS=PASS")
print("COMBINED_REQUEST_COUNT=" + str(value["combined_request_count"]))
print("COMBINED_RESCUED_FEASIBLE_COUNT=" + str(value["combined_rescued_feasible_count"]))
print("ADAPTIVE_TWO_TIER_QUERY_CONTRACT_READY=true")
print("ADAPTIVE_RUNTIME_IMPLEMENTATION_READY=false")
print("MODEL_FEATURE_WIRING_READY=false")
print("TRAINING_RESUME_READY=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PREFLIGHT_RC=" + sys.argv[2])
print("PATCH_RC=" + sys.argv[3])
print("R0L_RC=" + sys.argv[4])
print("VERIFY_RC=" + sys.argv[5])
print("ROLLBACK_APPLIED=false")
print("RESULT=/tmp/a_x/121R0L_stratified_calibration_and_adaptive_query_readiness.json")
print("R0L_SUMMARY=/tmp/a_x/121R0L_SUMMARY.txt")
print("LOG=/tmp/a_x/121R0L_R1_repair_combined_retry_record_schema.log")
PY

cat "$SUMMARY"
cat "$R0L_SUMMARY"
exit 0
