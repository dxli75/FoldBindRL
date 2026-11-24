#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
QUERYABLE="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
SENTINEL="$PROJECT/cache/rotamer_sentinel_aggregates/4961a43157b299d256e8c5961f432f15ef21586d9e5c0a0c2ce852ffa13d7074.json"
DIRECTIONAL="$PROJECT/cache/directional_rotamer_geometry/79c164990b2434cbfaffc05a8cb08f4dffa2d0a9724212ff984aeb834bcca4f1.json"
LAUNCHER="$PROJECT/scripts/run/launch_r2s_mixed_tier_gpu_canary.sh"
RANKED="$TMP_ROOT/121R2S_R1_ranked_queryable_contexts.json"
RANKING="$TMP_ROOT/121R2S_R1_physics_supported_tier_b_ranking.json"
SUMMARY="$TMP_ROOT/121R2S_R1_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2S_R1_rank_physics_supported_tier_b_and_resume_gpu_canary.log"
mkdir -p "$TMP_ROOT";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2S_R1_LAUNCH_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$QUERYABLE" "$SENTINEL" "$DIRECTIONAL" "$LAUNCHER";do test -f "$p"||fail 149 "MISSING:$p";done

"$PYTHON" - "$QUERYABLE" "$SENTINEL" "$DIRECTIONAL" "$RANKED" "$RANKING" >>"$LOG" 2>&1 <<'PY'
import json,sys
from collections import defaultdict
from pathlib import Path
query,sentinel,directional=map(lambda p:json.loads(Path(p).read_text(encoding="utf-8")),sys.argv[1:4])
scores=defaultdict(float); reasons=defaultdict(set)
positive_tokens=("PASS_COARSE_GEOMETRY","PASS_INTERACTION_GEOMETRY","INTERACTION_READY","FEASIBLE","PACKABLE")
count_fields=("coarse_geometry_pass_count","interaction_ready_candidate_count","directional_pass_count","pass_count","feasible_count","compatible_candidate_count")
def walk(value,inherited=None):
 if isinstance(value,dict):
  cid=value.get("context_id") or value.get("source_context_id") or inherited
  if cid is not None:
   cid=str(cid)
   for key in count_fields:
    raw=value.get(key)
    if isinstance(raw,(int,float)) and raw>0:scores[cid]+=float(raw);reasons[cid].add(key)
   for key,val in value.items():
    if isinstance(val,str) and any(t in val.upper() for t in positive_tokens):scores[cid]+=1.0;reasons[cid].add(key+":"+val)
  for child in value.values():walk(child,cid)
 elif isinstance(value,list):
  for child in value:walk(child,inherited)
walk(sentinel);walk(directional)
records=list(query["records"])
ranked=sorted(records,key=lambda r:(-scores.get(str(r["context_id"]),0.0),-int(r["unknown_queryable_action_count"]),str(r["context_id"])))
positive=[r for r in ranked if scores.get(str(r["context_id"]),0)>0]
if len(positive)<2:raise RuntimeError("fewer than two Tier B contexts have bound positive pre-MCTS physics evidence")
query["records"]=positive+ [r for r in ranked if r not in positive]
query["selection_semantics"]="PRE_MCTS_SENTINEL_AND_DIRECTIONAL_PHYSICS_RANK_ONLY"
query["terminal_information_used"]=False
Path(sys.argv[4]).write_text(json.dumps(query,sort_keys=True,separators=(",",":")),encoding="utf-8")
report={"status":"PASS","positive_tier_b_context_count":len(positive),"selected_context_ids":[str(r["context_id"]) for r in positive[:2]],"selected_scores":[scores[str(r["context_id"])] for r in positive[:2]],"selected_reasons":[sorted(reasons[str(r["context_id"])]) for r in positive[:2]],"terminal_information_used":False,"physical_thresholds_changed":False}
Path(sys.argv[5]).write_text(json.dumps(report,sort_keys=True)+"\n");print(json.dumps(report,sort_keys=True))
PY
RC=$?;test "$RC" -eq 0||fail 149 "PHYSICS_SUPPORTED_TIER_B_RANKING_FAILED"

# Reuse the already installed, syntax-checked R2S GPU runner and exact runtime
# assets, changing only the ordering of the Tier B canary records.
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
POINTER="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
SOURCE="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
RUNNER="$PROJECT/scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py"
CHECKPOINT_SHA="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$POINTER")";CHECKPOINT="$(find "$PROJECT/checkpoints" -type f -name "$CHECKPOINT_SHA.pt" -print -quit)"
mapfile -t V < <("$PYTHON" - "$PROJECT" "$CONFIG" <<'PY'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]);c=json.load(open(sys.argv[2]));q=lambda v:str((pathlib.Path(v) if pathlib.Path(v).is_absolute() else p/v).resolve())
for v in (c["artifacts"]["field"],c["artifacts"]["scaffold_root"],c["on_demand_packing"]["rotamer_index_artifact"],c["on_demand_packing"]["geometry_audit"],c["on_demand_packing"]["receptor"]):print(q(v))
PY
)
for p in "$RUNNER" "$CHECKPOINT" "${V[@]}";do test -e "$p"||fail 149 "RUNTIME_ASSET_MISSING:$p";done
NOHUP="$TMP_ROOT/121R2S_R1_mixed_tier_gpu_canary.nohup";PID_FILE="$TMP_ROOT/121R2S_R1_mixed_tier_gpu_canary.pid";rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2S_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" RUNNER="$RUNNER" SOURCE="$SOURCE" QUERYABLE="$RANKED" VERIFIED="$VERIFIED" MASK="$MASK" FIELD="${V[0]}" SCAFFOLD="${V[1]}" INDEX="${V[2]}" AUDIT="${V[3]}" RECEPTOR="${V[4]}" CHECKPOINT="$CHECKPOINT" bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!;echo "$PID">"$PID_FILE";sleep 1
if ! kill -0 "$PID" 2>/dev/null && test ! -f "$TMP_ROOT/121R2S_SUMMARY.txt";then fail 149 "BACKGROUND_TARGETED_CANARY_DID_NOT_START";fi
{ echo "STAGE_121R2S_R1_LAUNCH_STATUS=PASS";echo "PHYSICS_SUPPORTED_TIER_B_RANKING_READY=true";echo "SELECTION_USES_PRE_MCTS_EVIDENCE_ONLY=true";echo "TERMINAL_INFORMATION_USED=false";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "TARGETED_MIXED_TIER_GPU_CANARY_LAUNCHED=true";echo "PID=$PID";echo "PID_FILE=$PID_FILE";echo "NOHUP_LOG=$NOHUP";echo "RUN_SUMMARY=$TMP_ROOT/121R2S_SUMMARY.txt";echo "RANKING=$RANKING";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "NEXT_STAGE_AFTER_YIELD=121R2T_WIRE_MIXED_TIER_WAVE_SCHEDULER_AND_EXECUTE_CONTINUATION_CANARY";}|tee "$SUMMARY"
