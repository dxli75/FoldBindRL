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
INPUT_INIT="$PROJECT/src/foldbindrl/input/__init__.py"
DESIGN_LOADER="$PROJECT/src/foldbindrl/input/design_request_loader.py"
INSTALLER="$PROJECT/scripts/admin/10_initialize_input_layer.sh"
SUMMARY="$TMP_ROOT/121R2H_R3_R2_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2H_R3_R2_install_lazy_input_boundary_and_resume.log"
BACKUP="$TMP_ROOT/foldbindrl_stage121r2h_r3_r2_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2H_R3_R2_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "BACKUP=$BACKUP"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$WORKPLAN" "$CONTEXT" "$FIELD" "$INDEX" "$GEOMETRY_AUDIT" "$RECEPTOR" "$INPUT_INIT" "$DESIGN_LOADER"; do
  test -f "$path" || fail 133 "MISSING:$path"
done
test -d "$SCAFFOLD_ROOT" || fail 133 "SCAFFOLD_ROOT_MISSING"

cp -p "$INPUT_INIT" "$BACKUP/input_init.py"
cp -p "$DESIGN_LOADER" "$BACKUP/design_request_loader.py"
[ ! -f "$INSTALLER" ] || cp -p "$INSTALLER" "$BACKUP/10_initialize_input_layer.sh"

"$PYTHON" - "$INPUT_INIT" "$DESIGN_LOADER" "$INSTALLER" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys

input_init,loader,installer=map(Path,sys.argv[1:])

lazy='''"""FoldBindRL input API with cycle-safe lazy public exports."""

from __future__ import annotations

from importlib import import_module

_EXPORTS = {
    "DesignRequestLoader": (".design_request_loader", "DesignRequestLoader"),
    "RequestLoadError": (".design_request_loader", "RequestLoadError"),
    "InputValidationError": (".input_validator", "InputValidationError"),
    "InputValidator": (".input_validator", "InputValidator"),
    "ValidatedInput": (".input_validator", "ValidatedInput"),
    "LoadedStructure": (".structure_loader", "LoadedStructure"),
    "ResidueKey": (".structure_loader", "ResidueKey"),
    "StructureLoadError": (".structure_loader", "StructureLoadError"),
    "StructureLoader": (".structure_loader", "StructureLoader"),
    "TargetPatchError": (".target_patch_validator", "TargetPatchError"),
    "TargetPatchValidator": (".target_patch_validator", "TargetPatchValidator"),
}

__all__ = sorted(_EXPORTS)

def __getattr__(name: str):
    try:
        module_name, attribute = _EXPORTS[name]
    except KeyError as error:
        raise AttributeError(name) from error
    value = getattr(import_module(module_name, __name__), attribute)
    globals()[name] = value
    return value
'''
input_init.write_text(lazy,encoding="utf-8",newline="\n")

text=loader.read_text(encoding="utf-8")
text=text.replace("from typing import Any, Mapping, TypeVar, Union, get_args, get_origin, get_type_hints",
                  "from typing import TYPE_CHECKING, Any, Mapping, TypeVar, Union, get_args, get_origin, get_type_hints")
text=text.replace("from foldbindrl.runtime import ProjectPaths\n","")
text=text.replace("from foldbindrl.runtime.paths import ProjectPaths\n","")
anchor="from foldbindrl.schema import DesignRequest\n"
addition="from foldbindrl.schema import DesignRequest\n\nif TYPE_CHECKING:\n    from foldbindrl.runtime.paths import ProjectPaths\n"
if "if TYPE_CHECKING:" not in text:
    if anchor not in text: raise RuntimeError("DesignRequest import anchor absent")
    text=text.replace(anchor,addition,1)
loader.write_text(text,encoding="utf-8",newline="\n")

if installer.is_file():
    text=installer.read_text(encoding="utf-8")
    start=text.find('    cat >"$payload/src/foldbindrl/input/__init__.py" <<\'PY\'\n')
    if start >= 0:
        body=start+len('    cat >"$payload/src/foldbindrl/input/__init__.py" <<\'PY\'\n')
        end=text.find("\nPY\n",body)
        if end < 0: raise RuntimeError("input init installer terminator absent")
        text=text[:body]+lazy+text[end:]
    text=text.replace("from foldbindrl.runtime import ProjectPaths","from foldbindrl.runtime.paths import ProjectPaths")
    installer.write_text(text,encoding="utf-8",newline="\n")
print("LAZY_INPUT_PACKAGE_BOUNDARY_PATCH=PASS")
print("DESIGN_LOADER_RUNTIME_IMPORT_REMOVED=PASS")
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$INPUT_INIT" "$DESIGN_LOADER" >>"$LOG" 2>&1 || fail 133 "SYNTAX_FAILED"

for code in \
  'from foldbindrl.interaction_field.field_cache import FieldCache; print("FIELDCACHE_COLD_IMPORT=PASS")' \
  'from foldbindrl.input.structure_loader import StructureLoader; print("STRUCTURE_SUBMODULE_IMPORT=PASS")' \
  'from foldbindrl.input import DesignRequestLoader, StructureLoader; print("LAZY_PUBLIC_INPUT_API=PASS")' \
  'import foldbindrl.input; import foldbindrl.runtime; from foldbindrl.runtime import StaticGeometryResolver; print("INPUT_RUNTIME_ORDER=PASS")' \
  'import foldbindrl.runtime; import foldbindrl.input; print("RUNTIME_INPUT_ORDER=PASS")'; do
  PYTHONPATH="$PROJECT/src" "$PYTHON" -c "$code" >>"$LOG" 2>&1 || fail 133 "COLD_IMPORT_REGRESSION_FAILED"
done

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$WORKPLAN" >>"$LOG" 2>&1 <<'PY'
import sys
from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader
_,doc=RotamerScreenWorkplanReader().load(sys.argv[1])
assert doc["task_count"]==2046 and doc["scheduled_context_count"]==512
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
  echo "STAGE_121R2H_R3_R2_LAUNCH_STATUS=PASS"
  echo "LAZY_INPUT_PACKAGE_BOUNDARY_READY=true"
  echo "FIELDCACHE_CIRCULAR_IMPORT_REPAIRED=true"
  echo "COLD_IMPORT_REGRESSION_TESTS_PASS=true"
  echo "GENERATION4_MASKED_WORKPLAN_REUSED=true"
  echo "SHARD_COUNT=32"
  echo "WORKER_COUNT=$WORKERS"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "WORKPLAN_SHA256=$WORKPLAN_SHA"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2I_AGGREGATE_SENTINEL_AND_LAUNCH_DEEP_REVERIFICATION"
  echo "BACKUP=$BACKUP"
  echo "LOG=$LOG"
} | tee "$SUMMARY"
