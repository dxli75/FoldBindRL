#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
NORMALIZED="$TMP_ROOT/121R2S_R3_normalized_directional_actions.json"
SCHEMA_AUDIT="$TMP_ROOT/121R2S_R3_directional_action_schema.json"
R2="$PROJECT/scripts/admin/121R2S_R2_bind_action_level_physics_support_and_resume_deep_gpu_canary.sh"
RESUMER="$TMP_ROOT/121R2S_R4_resumed_r2.sh"
SUMMARY="$TMP_ROOT/121R2S_R4_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2S_R4_repair_normalized_view_binding_and_resume.log"
mkdir -p "$TMP_ROOT";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2S_R4_LAUNCH_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "NORMALIZED_DIRECTIONAL_VIEW_CHANGED=false";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$NORMALIZED" "$SCHEMA_AUDIT" "$R2";do test -f "$p"||fail 152 "MISSING:$p";done

"$PYTHON" - "$NORMALIZED" "$SCHEMA_AUDIT" >>"$LOG" 2>&1 <<'PY'
import json,sys
n=json.load(open(sys.argv[1]));a=json.load(open(sys.argv[2]))
if n.get("contract")!="generation4-normalized-pre-mcts-directional-action-view-v1" or n.get("terminal_information_used") is not False:raise RuntimeError("normalized directional contract differs")
if a.get("normalized_context_count")!=30 or a.get("normalized_action_count")!=76:raise RuntimeError("normalized directional inventory differs")
print("NORMALIZED_DIRECTIONAL_VIEW_PREFLIGHT=PASS")
PY
cp -a "$R2" "$RESUMER"
"$PYTHON" - "$RESUMER" "$NORMALIZED" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import re,sys
p=Path(sys.argv[1]);s=p.read_text(encoding="utf-8")
pattern=r'^DIRECTIONAL=.*$'
replacement='DIRECTIONAL="'+sys.argv[2]+'"'
updated,count=re.subn(pattern,replacement,s,count=1,flags=re.MULTILINE)
if count!=1:raise RuntimeError("R2 DIRECTIONAL assignment was not found exactly once")
p.write_text(updated,encoding="utf-8");print("NORMALIZED_DIRECTIONAL_VIEW_BINDING=PASS")
PY
chmod 750 "$RESUMER"

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" bash "$RESUMER" >>"$LOG" 2>&1
RC=$?
set -e
if test "$RC" -ne 0;then fail 152 "RESUMED_R2_LAUNCH_FAILED";fi
test -f "$TMP_ROOT/121R2S_R2_LAUNCH_SUMMARY.txt"||fail 152 "RESUMED_R2_LAUNCH_SUMMARY_ABSENT"
{
 echo "STAGE_121R2S_R4_LAUNCH_STATUS=PASS";echo "NORMALIZED_DIRECTIONAL_VIEW_BINDING_REPAIRED=true";echo "NORMALIZED_CONTEXT_COUNT=30";echo "NORMALIZED_ACTION_COUNT=76";echo "SOURCE_DIRECTIONAL_ARTIFACT_CHANGED=false";echo "TERMINAL_INFORMATION_USED=false";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "RESUMED_R2_LAUNCH_STATUS=PASS";echo "PID_FILE=$TMP_ROOT/121R2S_R2_mixed_tier_gpu_canary.pid";echo "NOHUP_LOG=$TMP_ROOT/121R2S_R2_mixed_tier_gpu_canary.nohup";echo "RUN_SUMMARY=$TMP_ROOT/121R2S_SUMMARY.txt";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "NEXT_STAGE_AFTER_YIELD=121R2T_WIRE_MIXED_TIER_WAVE_SCHEDULER_AND_EXECUTE_CONTINUATION_CANARY";
}|tee "$SUMMARY"
