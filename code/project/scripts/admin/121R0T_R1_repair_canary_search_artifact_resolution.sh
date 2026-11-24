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
R1_SUMMARY="$TMP/121R0T_R1_SUMMARY.txt"
LOG="$TMP/121R0T_R1_repair_canary_search_artifact_resolution.log"

mkdir -p "$TMP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  cat > "$R1_SUMMARY" <<EOF
STAGE_121R0T_R1_STATUS=FAIL
RC=121791
REASON=$reason
ROLLBACK_APPLIED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
  cat "$R1_SUMMARY"
  exit 121
}

test -s "$DIAG" || fail "R0T_DIAGNOSTIC_ABSENT"
test -s "$CANARY" || fail "R0S_CANARY_RESULT_ABSENT"

"$PYTHON" - "$DIAG" <<'PY' || fail "PATCH_FAILED"
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '    search = load(Path(canary["search_run_path"]))\n'
new = '''    search_reference = (\n+        canary.get("search_run_path")\n+        or canary.get("search_artifact")\n+        or canary.get("search_artifact_path")\n+        or canary.get("cache_path")\n+    )\n+    if search_reference:\n+        search_path = Path(str(search_reference))\n+    else:\n+        search_path = Path("/tmp/a_x/121R0S_search.json")\n+    if not search_path.is_file():\n+        sha = canary.get("search_artifact_sha256")\n+        if sha:\n+            search_path = Path(args.store_root).parents[0] / "production_mcts_search_runs" / (str(sha) + ".json")\n+    if not search_path.is_file():\n+        raise RuntimeError(f"bounded canary search artifact cannot be resolved: {search_path}")\n+    search = load(search_path)\n+'''
if old not in text:
    if 'search_reference = (' in text:
        raise SystemExit(0)
    raise RuntimeError("R0T search artifact patch anchor absent")
text = text.replace(old, new, 1)
text = text.replace(
    'canary.get("observation_count_increment", 0)',
    'canary.get("observation_count_increment", canary.get("observation_increment", 0))',
)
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
    'store_inventory_count','current_provider_observation_count',
    'search_on_demand_request_count','search_persistent_cache_hit_count',
    'search_persistent_cache_miss_count','canary_observation_increment',
    'second_tier_call_count','rescued_feasible_count',
    'feature_payload_complete_count','search_provenance_complete_count'):
    lines.append(key.upper() + '=' + str(x[key]))
for key in (
    'effective_decision_equivalence_verified',
    'cache_miss_observation_coverage_complete',
    'all_request_observation_coverage_complete',
    'model_input_wiring_ready'):
    lines.append(key.upper() + '=' + str(x[key]).lower())
lines += [
    'TRAINING_SHOULD_REMAIN_PAUSED=true',
    'MODEL_AND_CHECKPOINT_CHANGED=false',
    'ACTION_MASK_CHANGED=false',
    'TERMINAL_REWARD_CHANGED=false',
    'GPU_REQUIRED=false',
    'NEXT_STAGE=121R0U_ENRICH_SHADOW_OBSERVATION_FEATURE_PROVENANCE_AND_CACHE_HIT_COVERAGE',
    'RESULT=/tmp/a_x/121R0T_production_shadow_coverage_and_model_input_readiness.json',
    'STDERR=/tmp/a_x/121R0T_production_shadow_coverage_and_model_input_readiness.stderr',
]
open(sys.argv[2], 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
PY

cat > "$R1_SUMMARY" <<EOF
STAGE_121R0T_R1_STATUS=PASS
CANARY_SEARCH_ARTIFACT_RESOLUTION_REPAIRED=true
LEGACY_AND_CURRENT_CANARY_SCHEMA_SUPPORTED=true
OBSERVATION_INCREMENT_ALIAS_SUPPORTED=true
R0T_AUDIT_REEXECUTED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
RESULT=$RESULT
SUMMARY=$SUMMARY
LOG=$LOG
EOF

cat "$R1_SUMMARY"
cat "$SUMMARY"
cat "$RESULT"

