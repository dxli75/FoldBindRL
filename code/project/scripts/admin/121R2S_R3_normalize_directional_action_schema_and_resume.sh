#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SOURCE="$PROJECT/cache/directional_rotamer_geometry/79c164990b2434cbfaffc05a8cb08f4dffa2d0a9724212ff984aeb834bcca4f1.json"
R2="$PROJECT/scripts/admin/121R2S_R2_bind_action_level_physics_support_and_resume_deep_gpu_canary.sh"
NORMALIZED="$TMP_ROOT/121R2S_R3_normalized_directional_actions.json"
RESUMER="$TMP_ROOT/121R2S_R3_resumed_r2.sh"
AUDIT="$TMP_ROOT/121R2S_R3_directional_action_schema.json"
SUMMARY="$TMP_ROOT/121R2S_R3_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2S_R3_normalize_directional_action_schema_and_resume.log"
mkdir -p "$TMP_ROOT";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2S_R3_LAUNCH_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "SOURCE_DIRECTIONAL_ARTIFACT_CHANGED=false";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$SOURCE" "$R2";do test -f "$p"||fail 151 "MISSING:$p";done

set +e
"$PYTHON" - "$SOURCE" "$NORMALIZED" "$AUDIT" >>"$LOG" 2>&1 <<'PY'
import json,sys
from pathlib import Path
source=json.load(open(sys.argv[1]));rows=[];seen=set()
def walk(v):
 if isinstance(v,dict):
  directional=v.get("directional_evaluation")
  cid=v.get("context_id");pos=v.get("residue_index_zero_based");aa=v.get("amino_acid")
  if isinstance(directional,dict) and directional.get("status")=="PASS_INTERACTION_GEOMETRY" and directional.get("directional_geometry_ready") is True and isinstance(cid,str) and isinstance(pos,int) and isinstance(aa,str) and len(aa)==1:
   key=(cid,pos,aa)
   if key not in seen:
    seen.add(key);rows.append({"context_id":cid,"position":pos,"amino_acid":aa,"status":"PASS_INTERACTION_GEOMETRY","source_candidate_id":str(v.get("candidate",{}).get("candidate_id","")),"interaction_geometry_score":float(directional.get("interaction_geometry_score",0.0)),"terminal_information_used":False})
  for x in v.values():walk(x)
 elif isinstance(v,list):
  for x in v:walk(x)
walk(source)
if len(rows)<2:raise RuntimeError("normalized directional action inventory is too small")
contexts=sorted({r["context_id"] for r in rows});doc={"contract":"generation4-normalized-pre-mcts-directional-action-view-v1","status":"PASS","source_directional_artifact_sha256":Path(sys.argv[1]).stem,"terminal_information_used":False,"context_count":len(contexts),"action_count":len(rows),"records":sorted(rows,key=lambda r:(r["context_id"],r["position"],r["amino_acid"]))}
Path(sys.argv[2]).write_text(json.dumps(doc,sort_keys=True,separators=(",",":")),encoding="utf-8");audit={"status":"PASS","source_schema_position_field":"residue_index_zero_based","source_schema_status_field":"directional_evaluation.status","normalized_context_count":len(contexts),"normalized_action_count":len(rows),"terminal_information_used":False,"source_artifact_changed":False};Path(sys.argv[3]).write_text(json.dumps(audit,sort_keys=True)+"\n");print(json.dumps(audit,sort_keys=True))
PY
RC=$?
set -e
test "$RC" -eq 0||fail 151 "DIRECTIONAL_ACTION_SCHEMA_NORMALIZATION_FAILED"

cp -a "$R2" "$RESUMER"
"$PYTHON" - "$RESUMER" "$SOURCE" "$NORMALIZED" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text(encoding="utf-8");old='DIRECTIONAL="'+sys.argv[2]+'"';new='DIRECTIONAL="'+sys.argv[3]+'"'
if old not in s:raise RuntimeError("R2 directional source anchor differs")
p.write_text(s.replace(old,new,1),encoding="utf-8");print("R2_NORMALIZED_DIRECTIONAL_VIEW_BINDING=PASS")
PY
chmod 750 "$RESUMER"

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" bash "$RESUMER" >>"$LOG" 2>&1
RC=$?
set -e
test "$RC" -eq 0||fail 151 "RESUMED_R2_LAUNCH_FAILED"
test -f "$TMP_ROOT/121R2S_R2_LAUNCH_SUMMARY.txt"||fail 151 "RESUMED_R2_SUMMARY_ABSENT"
{
 echo "STAGE_121R2S_R3_LAUNCH_STATUS=PASS";echo "DIRECTIONAL_ACTION_SCHEMA_NORMALIZED=true";echo "SOURCE_POSITION_FIELD=residue_index_zero_based";echo "SOURCE_STATUS_FIELD=directional_evaluation.status";echo "SOURCE_DIRECTIONAL_ARTIFACT_CHANGED=false";echo "TERMINAL_INFORMATION_USED=false";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "RESUMED_R2_LAUNCH_STATUS=PASS";echo "PID_FILE=$TMP_ROOT/121R2S_R2_mixed_tier_gpu_canary.pid";echo "NOHUP_LOG=$TMP_ROOT/121R2S_R2_mixed_tier_gpu_canary.nohup";echo "RUN_SUMMARY=$TMP_ROOT/121R2S_SUMMARY.txt";echo "AUDIT=$AUDIT";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "NEXT_STAGE_AFTER_YIELD=121R2T_WIRE_MIXED_TIER_WAVE_SCHEDULER_AND_EXECUTE_CONTINUATION_CANARY";
}|tee "$SUMMARY"
