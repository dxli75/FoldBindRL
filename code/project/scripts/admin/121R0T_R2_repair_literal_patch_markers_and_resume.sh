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
R2_SUMMARY="$TMP/121R0T_R2_SUMMARY.txt"
LOG="$TMP/121R0T_R2_repair_literal_patch_markers_and_resume.log"

mkdir -p "$TMP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  cat > "$R2_SUMMARY" <<EOF
STAGE_121R0T_R2_STATUS=FAIL
RC=121792
REASON=$reason
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
  cat "$R2_SUMMARY"
  exit 121
}

test -s "$DIAG" || fail "R0T_DIAGNOSTIC_ABSENT"
test -s "$CANARY" || fail "R0S_CANARY_RESULT_ABSENT"

"$PYTHON" - "$DIAG" <<'PY' || fail "DIAGNOSTIC_REPAIR_FAILED"
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

# R1 accidentally serialized unified-diff '+' markers into Python source.
text = "\n".join(line[1:] if line.startswith("+") else line for line in text.splitlines()) + "\n"

# Also support a server where R1 did not persist its patch.
old = '    search = load(Path(canary["search_run_path"]))\n'
new = '''    search_reference = (
        canary.get("search_run_path")
        or canary.get("search_artifact")
        or canary.get("search_artifact_path")
        or canary.get("cache_path")
    )
    search_path = Path(str(search_reference)) if search_reference else Path("/tmp/a_x/121R0S_search.json")
    if not search_path.is_file():
        sha = canary.get("search_artifact_sha256")
        if sha:
            search_path = Path(args.store_root).parent / "production_mcts_search_runs" / (str(sha) + ".json")
    if not search_path.is_file():
        raise RuntimeError(f"bounded canary search artifact cannot be resolved: {search_path}")
    search = load(search_path)
'''
if old in text:
    text = text.replace(old, new, 1)
text = text.replace(
    'canary.get("observation_count_increment", 0)',
    'canary.get("observation_count_increment", canary.get("observation_increment", 0))',
)
path.write_text(text, encoding="utf-8")
PY

"$PYTHON" -m py_compile "$DIAG" || fail "SYNTAX_FAILED_AFTER_REPAIR"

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

cat > "$R2_SUMMARY" <<EOF
STAGE_121R0T_R2_STATUS=PASS
LITERAL_PATCH_MARKERS_REMOVED=true
CANARY_SEARCH_ARTIFACT_SCHEMA_COMPATIBLE=true
R0T_AUDIT_REEXECUTED=true
GPU_REQUIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
RESULT=$RESULT
SUMMARY=$SUMMARY
LOG=$LOG
EOF

cat "$R2_SUMMARY"
cat "$SUMMARY"
cat "$RESULT"

