#!/usr/bin/env bash
set -u

PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
R2B="$PROJECT/scripts/admin/121R2B_wire_geometry_mask_into_fresh_puct.sh"
SUMMARY="$TMP_ROOT/121R2B_R2_SUMMARY.txt"
LOG="$TMP_ROOT/121R2B_R2_repair_verified_context_smoke_fixture_and_resume.log"
REPORT="$TMP_ROOT/foldbindrl_stage121r2b_r2_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$REPORT"
exec > >(tee "$LOG") 2>&1

fail() {
  rc=$1
  reason=$2
  {
    echo "STAGE_121R2B_R2_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_ROLLBACK_FROM_R2B_PRESERVED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

[ -f "$R2B" ] || fail 125 "R2B_INSTALLER_ABSENT"
cp "$R2B" "$REPORT/121R2B_wire_geometry_mask_into_fresh_puct.sh.before_r2"

"$PYTHON" - "$R2B" <<'PY'
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text()
if "verified_context_fixture" not in text:
    old='''allowed=tuple(int(value) for value in record["designable_interface_positions"])\n+task={\n+'''
    new='''allowed=tuple(int(value) for value in record["designable_interface_positions"])\n+amino_acids="ACDEFGHIKLMNPQRSTVWY"\n+alternatives=[]\n+for position in allowed:\n+    for amino_acid in amino_acids:\n+        if amino_acid == "A":\n+            continue\n+        alternatives.append({\n+            "packing_fingerprint": f"fixture:{position}:{amino_acid}",\n+            "assignments": [{\n+                "residue_index_zero_based": position,\n+                "amino_acid": amino_acid,\n+            }],\n+        })\n+verified_context_fixture={\n+    "context_id": record["context_id"],\n+    "sequence_length": len(sequence),\n+    "packing_alternatives": alternatives,\n+}\n+task={\n+'''
    old=old.replace("\n+", "\n")
    new=new.replace("\n+", "\n")
    if text.count(old) != 1:
        raise RuntimeError("smoke fixture insertion anchor differs")
    text=text.replace(old,new,1)
    old=''' "mutation_history":[],"remaining_budget":12,"viable_packing_fingerprints":[],\n+ "rotamer_assignments":[]},\n+}\n+tree=PackingPUCTTree(task=task,root_record={},verified_context={},maximum_branching=4,\n+'''
    new=''' "mutation_history":[],"remaining_budget":12,"viable_packing_fingerprints":[\n+     value["packing_fingerprint"] for value in alternatives\n+ ],\n+ "rotamer_assignments":[]},\n+}\n+tree=PackingPUCTTree(task=task,root_record={},verified_context=verified_context_fixture,maximum_branching=4,\n+'''
    old=old.replace("\n+", "\n")
    new=new.replace("\n+", "\n")
    if text.count(old) != 1:
        raise RuntimeError("smoke verified-context replacement anchor differs")
    text=text.replace(old,new,1)
path.write_text(text)
print("R2B_VERIFIED_CONTEXT_SMOKE_FIXTURE_REPAIR=PASS")
PY
REPAIR_RC=$?
[ "$REPAIR_RC" -eq 0 ] || fail 125 "SMOKE_FIXTURE_REPAIR_FAILED"

chmod 750 "$R2B"
PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" bash "$R2B"
R2B_RC=$?
[ "$R2B_RC" -eq 0 ] || fail 125 "RESUMED_R2B_FAILED"

"$PYTHON" - "$TMP_ROOT/121R2B_SUMMARY.txt" <<'PY'
from pathlib import Path
import sys
text=Path(sys.argv[1]).read_text()
required=(
    "STAGE_121R2B_STATUS=PASS",
    "FRESH_PUCT_DESIGNABLE_INTERFACE_FILTER_WIRED=true",
    "REPACK_ONLY_EXCLUDED_FROM_SEQUENCE_ACTIONS=true",
    "FROZEN_EXCLUDED_FROM_SEQUENCE_ACTIONS=true",
    "TREE_SNAPSHOT_MASK_IDENTITY_READY=true",
)
missing=[value for value in required if value not in text]
if missing:
    raise RuntimeError(f"R2B completion evidence missing: {missing}")
print("RESUMED_R2B_COMPLETION_AUDIT=PASS")
PY
AUDIT_RC=$?
[ "$AUDIT_RC" -eq 0 ] || fail 125 "R2B_COMPLETION_AUDIT_FAILED"

{
  echo "STAGE_121R2B_R2_STATUS=PASS"
  echo "VERIFIED_CONTEXT_SMOKE_FIXTURE_REPAIRED=true"
  echo "RESUMED_R2B_STATUS=PASS"
  echo "GEOMETRY_MASK_FRESH_PUCT_WIRED=true"
  echo "REAL_GPU_CANARY_EXECUTED=false"
  echo "PRODUCTION_LEARNING_CYCLE_WIRED=false"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE=121R2C_EXECUTE_FRESH_GPU_GEOMETRY_MASK_CANARY"
  echo "R2B_SUMMARY=$TMP_ROOT/121R2B_SUMMARY.txt"
  echo "REPORT=$REPORT"
  echo "LOG=$LOG"
} | tee "$SUMMARY"

exit 0
