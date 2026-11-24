#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
DIAG="$PROJECT/scripts/diagnostics/audit_production_shadow_coverage_and_model_input_readiness.py"
CANARY="$TMP/121R0S_bounded_production_shadow_canary.json"
STORE="$PROJECT/cache/adaptive_shadow_observations"
RESULT="$TMP/121R0T_production_shadow_coverage_and_model_input_readiness.json"
STDERR="$TMP/121R0T_production_shadow_coverage_and_model_input_readiness.stderr"
SUMMARY="$TMP/121R0T_SUMMARY.txt"
R3_SUMMARY="$TMP/121R0T_R3_SUMMARY.txt"
LOG="$TMP/121R0T_R3_normalize_observation_and_cache_counter_schema.log"

mkdir -p "$TMP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  cat > "$R3_SUMMARY" <<EOF
STAGE_121R0T_R3_STATUS=FAIL
RC=121793
REASON=$reason
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
  cat "$R3_SUMMARY"
  exit 121
}

test -s "$DIAG" || fail "R0T_DIAGNOSTIC_ABSENT"
test -s "$CANARY" || fail "R0S_CANARY_RESULT_ABSENT"
test -d "$STORE" || fail "ADAPTIVE_SHADOW_STORE_ABSENT"

"$PYTHON" - "$DIAG" <<'PY' || fail "SCHEMA_PATCH_FAILED"
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

# The authoritative AdaptiveShadowObservation field name from Stage 121R0N.
text = text.replace('"rescued_feasible"', '"rescued_feasible_in_shadow"')

# The authoritative persistent packing runtime counter from PackingPUCT executor.
text = text.replace(
    'search.get("persistent_packing_cache_miss_count", 0)',
    'search.get("persistent_packing_miss_count", search.get("persistent_packing_cache_miss_count", 0))',
)

if '"rescued_feasible"' in text:
    raise RuntimeError("legacy rescued_feasible field remains")
if 'rescued_feasible_in_shadow' not in text:
    raise RuntimeError("authoritative rescued field absent")
path.write_text(text, encoding="utf-8")
PY

"$PYTHON" -m py_compile "$DIAG" || fail "SYNTAX_FAILED"

"$PYTHON" "$DIAG" \
  --store-root "$STORE" \
  --canary-result "$CANARY" \
  --output "$RESULT" \
  > "$STDERR" 2>&1 || fail "AUDIT_RERUN_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY' || fail "SUMMARY_BUILD_FAILED"
import json, sys
x=json.load(open(sys.argv[1], encoding='utf-8'))
lines = [
    'STAGE_121R0T_STATUS=PASS',
    'SOURCE_PROCESSING=READ_ONLY_PERSISTENT_SHADOW_AUDIT',
    'SHADOW_RUNTIME_VALIDATED=' + str(x['shadow_runtime_validated']).lower(),
]
for key in (
    'store_inventory_count','invalid_document_count',
    'current_provider_observation_count','unique_request_fingerprint_count',
    'unique_geometry_fingerprint_count','search_on_demand_request_count',
    'search_persistent_cache_hit_count','search_persistent_cache_miss_count',
    'canary_observation_increment','second_tier_call_count',
    'rescued_feasible_count','feature_payload_complete_count',
    'search_provenance_complete_count'):
    lines.append(key.upper() + '=' + str(x[key]))
for key in (
    'effective_decision_equivalence_verified',
    'cache_miss_observation_coverage_complete',
    'all_request_observation_coverage_complete',
    'model_input_wiring_ready'):
    lines.append(key.upper() + '=' + str(x[key]).lower())
lines += [
    'TRAINING_SHOULD_REMAIN_PAUSED=' + str(x['training_should_remain_paused']).lower(),
    'MODEL_AND_CHECKPOINT_CHANGED=false',
    'ACTION_MASK_CHANGED=false',
    'TERMINAL_REWARD_CHANGED=false',
    'GPU_REQUIRED=false',
    'NEXT_STAGE=' + str(x['next_stage']),
    'RESULT=/tmp/a_x/121R0T_production_shadow_coverage_and_model_input_readiness.json',
    'STDERR=/tmp/a_x/121R0T_production_shadow_coverage_and_model_input_readiness.stderr',
]
open(sys.argv[2], 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
PY

"$PYTHON" - "$RESULT" <<'PY' || fail "RESULT_ASSERTION_FAILED"
import json, sys
x=json.load(open(sys.argv[1], encoding='utf-8'))
if x['invalid_document_count'] != 0:
    raise RuntimeError('persistent observation documents remain invalid')
if x['store_inventory_count'] < 316:
    raise RuntimeError('persistent observation inventory is unexpectedly incomplete')
if not x['shadow_runtime_validated']:
    raise RuntimeError('shadow runtime validation did not recover')
if not x['cache_miss_observation_coverage_complete']:
    raise RuntimeError('cache miss observation coverage differs')
PY

cat > "$R3_SUMMARY" <<EOF
STAGE_121R0T_R3_STATUS=PASS
AUTHORITATIVE_RESCUED_FEASIBLE_IN_SHADOW_SCHEMA_READY=true
PERSISTENT_PACKING_MISS_COUNTER_SCHEMA_READY=true
ALL_PERSISTENT_OBSERVATIONS_ACCEPTED=true
SHADOW_RUNTIME_VALIDATION_RECOVERED=true
CACHE_MISS_OBSERVATION_COVERAGE_VERIFIED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
RESULT=$RESULT
SUMMARY=$SUMMARY
LOG=$LOG
EOF

cat "$R3_SUMMARY"
cat "$SUMMARY"
cat "$RESULT"

