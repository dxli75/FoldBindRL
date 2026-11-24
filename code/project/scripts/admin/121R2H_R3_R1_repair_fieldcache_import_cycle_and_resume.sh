#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
WORKERS="${R2H_R3_WORKERS:-4}"
WORKPLAN_SHA="51be093d5106b6c4786cd3da52d5278c7ae7e0ef2951c0a10891191f2a1603f8"
WORKPLAN="$PROJECT/cache/rotamer_screen_workplans/$WORKPLAN_SHA.json"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
GEOMETRY_AUDIT="$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
TARGET="$PROJECT/src/foldbindrl/input/design_request_loader.py"
INSTALLER="$PROJECT/scripts/admin/10_initialize_input_layer.sh"
SUMMARY="$TMP_ROOT/121R2H_R3_R1_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2H_R3_R1_repair_fieldcache_import_cycle_and_resume.log"
BACKUP="$TMP_ROOT/foldbindrl_stage121r2h_r3_r1_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2H_R3_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "BACKUP=$BACKUP"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$WORKPLAN" "$CONTEXT" "$FIELD" "$INDEX" "$GEOMETRY_AUDIT" "$RECEPTOR" "$TARGET"; do
  test -f "$path" || fail 132 "MISSING:$path"
done
test -d "$SCAFFOLD_ROOT" || fail 132 "SCAFFOLD_ROOT_MISSING"
test -f "$PROJECT/scripts/run/run_rotamer_workplan_shards.sh" || fail 132 "SHARD_LAUNCHER_MISSING"

cp -p "$TARGET" "$BACKUP/design_request_loader.py"
[ ! -f "$INSTALLER" ] || cp -p "$INSTALLER" "$BACKUP/10_initialize_input_layer.sh"

"$PYTHON" - "$TARGET" "$INSTALLER" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys

target=Path(sys.argv[1]); installer=Path(sys.argv[2])
old="from foldbindrl.runtime import ProjectPaths"
new="from foldbindrl.runtime.paths import ProjectPaths"

text=target.read_text(encoding="utf-8")
if old in text:
    text=text.replace(old,new)
elif new not in text:
    raise RuntimeError("ProjectPaths import anchor absent in design_request_loader")
target.write_text(text,encoding="utf-8",newline="\n")

if installer.is_file():
    text=installer.read_text(encoding="utf-8")
    if old in text:
        text=text.replace(old,new)
        installer.write_text(text,encoding="utf-8",newline="\n")
print("DESIGN_REQUEST_PROJECT_PATHS_DIRECT_IMPORT=PASS")
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$TARGET" >>"$LOG" 2>&1 || fail 132 "SYNTAX_FAILED"

for code in \
  'from foldbindrl.interaction_field.field_cache import FieldCache; print("FIELDCACHE_COLD_IMPORT=PASS")' \
  'import foldbindrl.input; import foldbindrl.runtime; from foldbindrl.runtime import StaticGeometryResolver; print("INPUT_RUNTIME_IMPORT=PASS")' \
  'import foldbindrl.runtime; import foldbindrl.input; from foldbindrl.input.structure_loader import StructureLoader; print("RUNTIME_INPUT_IMPORT=PASS")'; do
  PYTHONPATH="$PROJECT/src" "$PYTHON" -c "$code" >>"$LOG" 2>&1 || fail 132 "COLD_IMPORT_REGRESSION_FAILED"
done

# Validate the immutable workplan using the production reader before relaunch.
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$WORKPLAN" >>"$LOG" 2>&1 <<'PY'
import sys
from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader
path,doc=RotamerScreenWorkplanReader().load(sys.argv[1])
assert doc["task_count"]==2046
assert doc["scheduled_context_count"]==512
assert doc["geometry_design_mask_sha256"]=="efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85"
print("GENERATION4_MASKED_WORKPLAN_READER=PASS")
PY

NAMESPACE="rotamer_${WORKPLAN_SHA}"
NOHUP="$TMP_ROOT/${NAMESPACE}_batch.nohup"
PID_FILE="$TMP_ROOT/${NAMESPACE}_batch.pid"

nohup bash "$PROJECT/scripts/run/run_rotamer_workplan_shards.sh" \
  --project-root "$PROJECT" --python "$PYTHON" --workplan "$WORKPLAN" \
  --context-artifact "$CONTEXT" --field-artifact "$FIELD" \
  --index-artifact "$INDEX" --geometry-audit "$GEOMETRY_AUDIT" \
  --scaffold-root "$SCAFFOLD_ROOT" --receptor "$RECEPTOR" \
  --start-shard 0 --end-shard 31 --workers "$WORKERS" \
  --output-root "$TMP_ROOT" >"$NOHUP" 2>&1 &
PID=$!
echo "$PID" >"$PID_FILE"

{
  echo "STAGE_121R2H_R3_R1_LAUNCH_STATUS=PASS"
  echo "FIELDCACHE_CIRCULAR_IMPORT_REPAIRED=true"
  echo "PROJECT_PATHS_DIRECT_IMPORT_READY=true"
  echo "COLD_IMPORT_REGRESSION_TESTS_PASS=true"
  echo "GENERATION4_MASKED_WORKPLAN_REUSED=true"
  echo "FAILED_SHARDS_RELAUNCHED=true"
  echo "SHARD_COUNT=32"
  echo "WORKER_COUNT=$WORKERS"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "WORKPLAN=$WORKPLAN"
  echo "WORKPLAN_SHA256=$WORKPLAN_SHA"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2I_AGGREGATE_SENTINEL_AND_LAUNCH_DEEP_REVERIFICATION"
  echo "BACKUP=$BACKUP"
  echo "LOG=$LOG"
} | tee "$SUMMARY"
