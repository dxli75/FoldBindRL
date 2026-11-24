#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TARGET="$PROJECT/scripts/admin/121R2G_build_generation4_full_context_rescreen_workplan.sh"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SUMMARY="$TMP_ROOT/121R2G_R1_SUMMARY.txt"
LOG="$TMP_ROOT/121R2G_R1_repair_authoritative_scaffold_sequence_and_resume.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2G_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_ARTIFACTS_CHANGED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -f "$TARGET" || fail 128 "R2G_SCRIPT_MISSING"

PATCH_RC=0
"$PYTHON" - "$TARGET" >>"$LOG" 2>&1 <<'PY' || PATCH_RC=$?
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text(encoding="utf-8")

old='''resolver=StaticGeometryResolver(project_root=project,context_artifact=context_path,
    field_artifact=field_path,scaffold_root=scaffold_root,receptor_path=receptor_path)
alphabet="ACDEFGHIKLMNPQRSTVWY"
contexts=[]; actions=[]
'''
new='''resolver=StaticGeometryResolver(project_root=project,context_artifact=context_path,
    field_artifact=field_path,scaffold_root=scaffold_root,receptor_path=receptor_path)
source_contexts=context_doc.get("contexts")
if not isinstance(source_contexts,list) or len(source_contexts)!=512:
    raise RuntimeError("source context inventory differs")
source_by_id={str(value["context_id"]):value for value in source_contexts}
alphabet="ACDEFGHIKLMNPQRSTVWY"
contexts=[]; actions=[]
'''
if text.count(old)!=1:
    raise RuntimeError(f"context authority anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)

old='''    bundle=resolver.resolve_bundle(context_id)
    sequence="".join(str(frame.residue_label) for frame in bundle.context.scaffold_backbone)
    if len(sequence)!=int(item["sequence_length"]):
        raise RuntimeError(f"sequence length differs:{context_id}")
'''
new='''    bundle=resolver.resolve_bundle(context_id)
    source=source_by_id.get(context_id)
    if not isinstance(source,dict):
        raise RuntimeError(f"source context absent:{context_id}")
    static_id=str(source.get("scaffold_static_id",""))
    static=resolver._scaffolds.get(static_id)
    if not isinstance(static,dict):
        raise RuntimeError(f"scaffold static authority absent:{context_id}:{static_id}")
    sequence=str(static.get("sequence","")).upper()
    if len(sequence)!=int(item["sequence_length"]):
        raise RuntimeError(f"authoritative scaffold sequence length differs:{context_id}")
    if any(value not in alphabet for value in sequence):
        raise RuntimeError(f"authoritative scaffold sequence is noncanonical:{context_id}")
'''
if text.count(old)!=1:
    raise RuntimeError(f"sequence construction anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)

path.write_text(text,encoding="utf-8")
print("R2G_AUTHORITATIVE_SCAFFOLD_SEQUENCE_PATCH=PASS")
PY
test "$PATCH_RC" -eq 0 || fail 128 "PATCH_FAILED"

chmod 750 "$TARGET"
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET" >>"$LOG" 2>&1
R2G_RC=$?
test "$R2G_RC" -eq 0 || fail 128 "RESUMED_R2G_FAILED"

"$PYTHON" - "$TMP_ROOT/121R2G_generation4_full_context_rescreen_workplan.json" >"$SUMMARY" <<'PY'
import json,sys
value=json.load(open(sys.argv[1],encoding="utf-8"))
if value.get("status")!="PASS" or value.get("context_count")!=512:
    raise RuntimeError("R2G result coverage differs")
print("STAGE_121R2G_R1_STATUS=PASS")
print("AUTHORITATIVE_SCAFFOLD_SEQUENCE_USED=true")
print("GENERATION4_FULL_CONTEXT_RESCREEN_WORKPLAN_READY=true")
print("CONTEXT_COUNT=512")
print("DESIGNABLE_POSITION_COUNT="+str(value["designable_position_count"]))
print("ACTION_COUNT="+str(value["action_count"]))
print("EXECUTION_STARTED=false")
print("WORKPLAN="+value["workplan_path"])
print("CSV="+value["csv_path"])
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("NEXT_STAGE="+value["next_stage"])
print("LOG=/tmp/a_x/121R2G_R1_repair_authoritative_scaffold_sequence_and_resume.log")
PY
AUDIT_RC=$?
test "$AUDIT_RC" -eq 0 || fail 128 "RESULT_AUDIT_FAILED"
cat "$SUMMARY"
