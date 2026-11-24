#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0J_R1 -- repair R0D/R0E nested classification field access,
# then re-run the read-only R0J classifier. No scientific value is changed.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
ADMIN="$PROJECT/scripts/admin/121R0J_classify_retry_yield_and_feature_wiring_readiness.sh"
R0D_RESULT="${R0D_RESULT:-$OUT_ROOT/121R0D_policy_physics_mismatch_classification.json}"
R0E_RESULT="${R0E_RESULT:-$OUT_ROOT/121R0E_opportunity_generation_and_atom_reachability.json}"
R0J_RESULT="$OUT_ROOT/121R0J_retry_yield_and_feature_wiring_readiness.json"
R0J_SUMMARY="$OUT_ROOT/121R0J_SUMMARY.txt"
SUMMARY="$OUT_ROOT/121R0J_R1_SUMMARY.txt"
LOG="$OUT_ROOT/121R0J_R1_repair_nested_classification_schema.log"
REPORT="$OUT_ROOT/foldbindrl_stage121r0j_r1_$(date -u +%Y%m%dT%H%M%SZ)_$$"
BACKUP="$REPORT/121R0J_classify_retry_yield_and_feature_wiring_readiness.sh.before"

mkdir -p "$OUT_ROOT" "$REPORT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0J_R1_STATUS=FAIL"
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
test -f "$ADMIN" || fail 121 "STAGE_R0J_ADMIN_MISSING"
test -f "$R0D_RESULT" || fail 121 "R0D_RESULT_MISSING"
test -f "$R0E_RESULT" || fail 121 "R0E_RESULT_MISSING"

"$PYTHON" - "$R0D_RESULT" "$R0E_RESULT" <<'PY' >>"$LOG" 2>&1
import json
import sys

for path, field in (
    (sys.argv[1], "policy_physics_mismatch_confirmed"),
    (sys.argv[2], "feature_semantics_mismatch_confirmed"),
):
    with open(path, encoding="utf-8") as handle:
        value = json.load(handle)
    classification = value.get("classification")
    if not isinstance(classification, dict) or classification.get(field) is not True:
        raise RuntimeError(f"required nested classification missing: {path}:{field}")
    print(f"NESTED_CLASSIFICATION=PASS:{field}")
PY
PREFLIGHT_RC=$?
test "$PREFLIGHT_RC" -eq 0 || fail 121 "NESTED_CLASSIFICATION_PREFLIGHT_FAILED"

cp -p "$ADMIN" "$BACKUP" || fail 121 "ADMIN_BACKUP_FAILED"

"$PYTHON" - "$ADMIN" <<'PY' >>"$LOG" 2>&1
import sys
from pathlib import Path

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
replacements = (
    (
        'if not r0d.get("policy_physics_mismatch_confirmed"):',
        'if not r0d.get("classification", {}).get("policy_physics_mismatch_confirmed"):',
    ),
    (
        'if not r0e.get("feature_semantics_mismatch_confirmed"):',
        'if not r0e.get("classification", {}).get("feature_semantics_mismatch_confirmed"):',
    ),
)
for old, new in replacements:
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"R0J nested-schema patch anchor count differs: {old!r}:{count}")
    source = source.replace(old, new, 1)
path.write_text(source, encoding="utf-8")
print("R0D_NESTED_CLASSIFICATION_PATH_REPAIRED=true")
print("R0E_NESTED_CLASSIFICATION_PATH_REPAIRED=true")
PY
PATCH_RC=$?
if test "$PATCH_RC" -ne 0; then
  cp -p "$BACKUP" "$ADMIN"
  ROLLBACK_APPLIED=true fail 121 "NESTED_CLASSIFICATION_PATCH_FAILED"
fi

R0J_RC=1
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$ADMIN" >>"$LOG" 2>&1
R0J_RC=$?
if test "$R0J_RC" -ne 0; then
  cp -p "$BACKUP" "$ADMIN"
  ROLLBACK_APPLIED=true fail 121 "REPAIRED_R0J_EXECUTION_FAILED"
fi

VERIFY_RC=1
"$PYTHON" - "$R0J_RESULT" "$R0J_SUMMARY" <<'PY' >>"$LOG" 2>&1
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS":
    raise RuntimeError("repaired R0J result is not PASS")
if value.get("rescued_feasible_count") != 1 or value.get("request_count") != 9:
    raise RuntimeError("repaired R0J evidence counts differ")
if value.get("model_feature_wiring_ready") is not False:
    raise RuntimeError("R0J prematurely enabled model feature wiring")
if value.get("training_resume_ready") is not False:
    raise RuntimeError("R0J prematurely resumed training")
summary = open(sys.argv[2], encoding="utf-8").read()
if "STAGE_121R0J_STATUS=PASS" not in summary:
    raise RuntimeError("repaired R0J summary is not PASS")
print("REPAIRED_R0J_RESULT=PASS")
PY
VERIFY_RC=$?
if test "$VERIFY_RC" -ne 0; then
  cp -p "$BACKUP" "$ADMIN"
  ROLLBACK_APPLIED=true fail 121 "REPAIRED_R0J_RESULT_VERIFICATION_FAILED"
fi

"$PYTHON" - "$R0J_RESULT" "$PREFLIGHT_RC" "$PATCH_RC" "$R0J_RC" "$VERIFY_RC" \
  >"$SUMMARY" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
print("STAGE_121R0J_R1_STATUS=PASS")
print("R0D_NESTED_CLASSIFICATION_PATH_REPAIRED=true")
print("R0E_NESTED_CLASSIFICATION_PATH_REPAIRED=true")
print("STAGE_121R0J_STATUS=PASS")
print("REQUEST_COUNT=" + str(value["request_count"]))
print("RESCUED_FEASIBLE_COUNT=" + str(value["rescued_feasible_count"]))
print("RESCUED_FEASIBLE_FRACTION=" + str(value["rescued_feasible_fraction"]))
print("PRIMARY_CLASSIFICATION=" + value["primary_classification"])
print("SECONDARY_CLASSIFICATION=" + value["secondary_classification"])
print("MODEL_FEATURE_WIRING_READY=false")
print("TRAINING_RESUME_READY=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("ACTION_MASK_CHANGED=false")
print("PHYSICAL_THRESHOLDS_CHANGED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PREFLIGHT_RC=" + sys.argv[2])
print("PATCH_RC=" + sys.argv[3])
print("R0J_RC=" + sys.argv[4])
print("VERIFY_RC=" + sys.argv[5])
print("ROLLBACK_APPLIED=false")
print("RESULT=/tmp/a_x/121R0J_retry_yield_and_feature_wiring_readiness.json")
print("R0J_SUMMARY=/tmp/a_x/121R0J_SUMMARY.txt")
print("LOG=/tmp/a_x/121R0J_R1_repair_nested_classification_schema.log")
PY

cat "$SUMMARY"
cat "$R0J_SUMMARY"
exit 0
