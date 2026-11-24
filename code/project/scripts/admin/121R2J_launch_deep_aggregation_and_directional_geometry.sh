#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
DEEP_SHA="4a4ffe4849b9da3fe2fd1af38b6b09a01f93e97735f8a3c8b7fcd591d3e51b14"
SENTINEL_AGG="$PROJECT/cache/rotamer_sentinel_aggregates/4961a43157b299d256e8c5961f432f15ef21586d9e5c0a0c2ce852ffa13d7074.json"
DEEP_WORKPLAN="$PROJECT/cache/rotamer_screen_workplans/$DEEP_SHA.json"
DEEP_SHARDS="$PROJECT/cache/rotamer_screen_shards/$DEEP_SHA"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
RUNNER="$PROJECT/scripts/run/run_r2j_generation4_deep_aggregation_and_directional_geometry.sh"
PID_FILE="$TMP_ROOT/121R2J_deep_aggregation_and_directional_geometry.pid"
NOHUP="$TMP_ROOT/121R2J_deep_aggregation_and_directional_geometry.nohup"
LAUNCH_SUMMARY="$TMP_ROOT/121R2J_LAUNCH_SUMMARY.txt"
RUN_SUMMARY="$TMP_ROOT/121R2J_SUMMARY.txt"
LOG="$TMP_ROOT/121R2J_launch_deep_aggregation_and_directional_geometry.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2J_LAUNCH_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$LAUNCH_SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$SENTINEL_AGG" "$DEEP_WORKPLAN" "$CONTEXT" "$FIELD" "$RECEPTOR"; do
  test -f "$path" || fail 135 "MISSING:$path"
done
test -d "$DEEP_SHARDS" || fail 135 "DEEP_SHARD_ROOT_MISSING"
DEEP_SHARD_COUNT=$(find "$DEEP_SHARDS" -maxdepth 1 -type f -name 'shard_*.json' | wc -l)
test "$DEEP_SHARD_COUNT" -eq 32 || fail 135 "DEEP_SHARD_COUNT_DIFFERS:$DEEP_SHARD_COUNT"

cat >"$RUNNER" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:?}"
PYTHON="${PYTHON:?}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
DEEP_SHA="4a4ffe4849b9da3fe2fd1af38b6b09a01f93e97735f8a3c8b7fcd591d3e51b14"
SENTINEL_AGG="$PROJECT/cache/rotamer_sentinel_aggregates/4961a43157b299d256e8c5961f432f15ef21586d9e5c0a0c2ce852ffa13d7074.json"
DEEP_WORKPLAN="$PROJECT/cache/rotamer_screen_workplans/$DEEP_SHA.json"
DEEP_SHARDS="$PROJECT/cache/rotamer_screen_shards/$DEEP_SHA"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
DEEP_RESULT="$TMP_ROOT/121R2J_generation4_deep_aggregate.json"
DEEP_STDERR="$TMP_ROOT/121R2J_generation4_deep_aggregate.stderr"
DIRECTIONAL_RESULT="$TMP_ROOT/121R2J_generation4_directional_geometry.json"
DIRECTIONAL_STDERR="$TMP_ROOT/121R2J_generation4_directional_geometry.stderr"
SUMMARY="$TMP_ROOT/121R2J_SUMMARY.txt"

fail_run() {
  local rc="$1" reason="$2"
  printf 'STAGE_121R2J_STATUS=FAIL\nRC=%s\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$rc" "$reason" >"$SUMMARY"
  exit "$rc"
}

PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/aggregate_deep_rotamer_shards.py" \
  --project-root "$PROJECT" --workplan "$DEEP_WORKPLAN" --context-artifact "$CONTEXT" \
  --source-sentinel-aggregate "$SENTINEL_AGG" --shard-root "$DEEP_SHARDS" \
  --output-context-limit 32 --minimum-pass-positions 1 --write \
  >"$DEEP_RESULT" 2>"$DEEP_STDERR" || fail_run 135 "DEEP_AGGREGATION_FAILED"

DEEP_AGG=$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$DEEP_RESULT")
test -f "$DEEP_AGG" || fail_run 135 "DEEP_AGGREGATE_ARTIFACT_MISSING"

PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/evaluate_directional_rotamer_geometry.py" \
  --project-root "$PROJECT" --deep-aggregate "$DEEP_AGG" --workplan "$DEEP_WORKPLAN" \
  --shard-root "$DEEP_SHARDS" --field-artifact "$FIELD" --receptor "$RECEPTOR" \
  --minimum-interaction-positions 1 --write \
  >"$DIRECTIONAL_RESULT" 2>"$DIRECTIONAL_STDERR" || fail_run 135 "DIRECTIONAL_GEOMETRY_FAILED"

"$PYTHON" - "$DEEP_RESULT" "$DIRECTIONAL_RESULT" "$SUMMARY" <<'PY'
import json,sys
deep=json.load(open(sys.argv[1])); directional=json.load(open(sys.argv[2]))
lines=["STAGE_121R2J_STATUS=PASS","GENERATION4_DEEP_AGGREGATION_COMPLETE=true","GENERATION4_DIRECTIONAL_GEOMETRY_COMPLETE=true",f"DEEP_CANDIDATE_SCREEN_COUNT={deep['candidate_screen_count']}",f"DEEP_COARSE_GEOMETRY_PASS_COUNT={deep['coarse_geometry_pass_count']}",f"DEEP_CONTEXT_WITH_PASS_COUNT={deep['context_with_pass_count']}",f"DEEP_SELECTED_CONTEXT_COUNT={deep['selected_context_count']}",f"DIRECTIONAL_CANDIDATE_COUNT={directional['coarse_pass_candidate_input_count']}",f"DIRECTIONAL_PASS_COUNT={directional['interaction_ready_candidate_count']}",f"DIRECTIONAL_SELECTED_CONTEXT_COUNT={directional['selected_context_count']}",f"DEEP_AGGREGATE={deep['cache_path']}",f"DIRECTIONAL_ARTIFACT={directional['cache_path']}","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false","NEXT_STAGE=121R2K_EXECUTE_GENERATION4_SIMULTANEOUS_SIDECHAIN_PACKING"]
open(sys.argv[3],"w").write("\n".join(lines)+"\n")
print("\n".join(lines))
PY
SH
chmod 750 "$RUNNER"

PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" \
nohup bash "$RUNNER" >"$NOHUP" 2>&1 &
PID=$!
echo "$PID" >"$PID_FILE"

{
  echo "STAGE_121R2J_LAUNCH_STATUS=PASS"
  echo "DEEP_SHARD_COUNT_VERIFIED=32"
  echo "BACKGROUND_DEEP_AGGREGATION_AND_DIRECTIONAL_GEOMETRY_LAUNCHED=true"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "RUN_SUMMARY=$RUN_SUMMARY"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2K_EXECUTE_GENERATION4_SIMULTANEOUS_SIDECHAIN_PACKING"
} | tee "$LAUNCH_SUMMARY"
