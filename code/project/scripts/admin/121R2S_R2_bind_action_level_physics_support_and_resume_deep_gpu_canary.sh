#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
QUERYABLE="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
DIRECTIONAL="$PROJECT/cache/directional_rotamer_geometry/79c164990b2434cbfaffc05a8cb08f4dffa2d0a9724212ff984aeb834bcca4f1.json"
RUNNER="$PROJECT/scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py";LAUNCHER="$PROJECT/scripts/run/launch_r2s_mixed_tier_gpu_canary.sh"
RANKED="$TMP_ROOT/121R2S_R2_action_supported_queryable_contexts.json";AUDIT="$TMP_ROOT/121R2S_R2_action_level_physics_support.json";SUMMARY="$TMP_ROOT/121R2S_R2_LAUNCH_SUMMARY.txt";LOG="$TMP_ROOT/121R2S_R2_bind_action_level_physics_support_and_resume_deep_gpu_canary.log";BACKUP="$TMP_ROOT/foldbindrl_stage121r2s_r2_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";:>"$LOG";fail(){ local rc="$1" reason="$2";{ echo "STAGE_121R2S_R2_LAUNCH_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$QUERYABLE" "$DIRECTIONAL" "$RUNNER" "$LAUNCHER";do test -f "$p"||fail 150 "MISSING:$p";done;cp -a "$RUNNER" "$BACKUP/"
"$PYTHON" - "$QUERYABLE" "$DIRECTIONAL" "$RANKED" "$AUDIT" >>"$LOG" 2>&1 <<'PY'
import json,sys
from collections import defaultdict
from pathlib import Path
q=json.load(open(sys.argv[1]));d=json.load(open(sys.argv[2]));supported=defaultdict(set)
def walk(v,cid=None):
 if isinstance(v,dict):
  cid=str(v.get("context_id") or v.get("source_context_id") or cid or "")
  status=" ".join(str(v.get(k,"")) for k in ("status","decision","geometry_status","directional_status"))
  positive=any(x in status.upper() for x in ("PASS_INTERACTION_GEOMETRY","INTERACTION_READY")) or v.get("interaction_ready") is True
  pos=v.get("position",v.get("residue_position"));aa=v.get("amino_acid",v.get("target_amino_acid"))
  if positive and cid and isinstance(pos,int) and isinstance(aa,str) and len(aa)==1:supported[cid].add((pos,aa))
  for x in v.values():walk(x,cid)
 elif isinstance(v,list):
  for x in v:walk(x,cid)
walk(d);order="ACDEFGHIKLMNPQRSTVWY";rows=[]
for r in q["records"]:
 cid=str(r["context_id"]);actions=supported.get(cid,set());mask=r["unknown_queryable_action_mask"];bound=[[False]*20 for _ in mask];kept=[]
 for pos,aa in sorted(actions):
  ai=order.find(aa)
  if 0<=pos<len(mask) and ai>=0 and bool(mask[pos][ai]):bound[pos][ai]=True;kept.append((pos,aa))
 if kept:
  x=dict(r);x["unknown_queryable_action_mask"]=bound;x["unknown_queryable_action_count"]=len(kept);x["canary_action_level_support"]=kept;rows.append(x)
if len(rows)<2:raise RuntimeError("fewer than two Tier B contexts retain action-level directional support")
rows.sort(key=lambda r:(-r["unknown_queryable_action_count"],str(r["context_id"])));q["records"]=rows;q["context_count"]=len(rows);q["unknown_queryable_action_count"]=sum(r["unknown_queryable_action_count"] for r in rows);q["selection_semantics"]="CANARY_PRE_MCTS_DIRECTIONAL_ACTION_SUPPORT";q["terminal_information_used"]=False
Path(sys.argv[3]).write_text(json.dumps(q,sort_keys=True,separators=(",",":")));report={"status":"PASS","supported_tier_b_context_count":len(rows),"supported_action_count":q["unknown_queryable_action_count"],"selected_context_ids":[r["context_id"] for r in rows[:2]],"selected_action_counts":[r["unknown_queryable_action_count"] for r in rows[:2]],"terminal_information_used":False,"physical_thresholds_changed":False,"query_inventory":"32_BY_0.995"};Path(sys.argv[4]).write_text(json.dumps(report,sort_keys=True)+"\n");print(json.dumps(report,sort_keys=True))
PY
RC=$?;test "$RC" -eq 0||fail 150 "ACTION_LEVEL_SUPPORT_BINDING_FAILED"
"$PYTHON" - "$RUNNER" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
repls=[("maximum_candidates_per_amino_acid=16,cumulative_probability=.99","maximum_candidates_per_amino_acid=32,cumulative_probability=.995"),("maximum_on_demand_proposals=16","maximum_on_demand_proposals=32")]
for old,new in repls:
 if new in s:continue
 if old not in s:raise RuntimeError("deep canary patch anchor differs: "+old)
 s=s.replace(old,new,1)
p.write_text(s);print("ACTION_SUPPORTED_DEEP_QUERY_CANARY_PATCH=PASS")
PY
"$PYTHON" -m py_compile "$RUNNER" >>"$LOG" 2>&1||fail 150 "RUNNER_SYNTAX_FAILED"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json";POINTER="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json";SOURCE="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json";VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json";MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
CHECKPOINT_SHA="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$POINTER")";CHECKPOINT="$(find "$PROJECT/checkpoints" -type f -name "$CHECKPOINT_SHA.pt" -print -quit)";mapfile -t V < <("$PYTHON" - "$PROJECT" "$CONFIG" <<'PY'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]);c=json.load(open(sys.argv[2]));q=lambda v:str((pathlib.Path(v) if pathlib.Path(v).is_absolute() else p/v).resolve())
for v in (c["artifacts"]["field"],c["artifacts"]["scaffold_root"],c["on_demand_packing"]["rotamer_index_artifact"],c["on_demand_packing"]["geometry_audit"],c["on_demand_packing"]["receptor"]):print(q(v))
PY
)
NOHUP="$TMP_ROOT/121R2S_R2_mixed_tier_gpu_canary.nohup";PID_FILE="$TMP_ROOT/121R2S_R2_mixed_tier_gpu_canary.pid";rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2S_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" RUNNER="$RUNNER" SOURCE="$SOURCE" QUERYABLE="$RANKED" VERIFIED="$VERIFIED" MASK="$MASK" FIELD="${V[0]}" SCAFFOLD="${V[1]}" INDEX="${V[2]}" AUDIT="${V[3]}" RECEPTOR="${V[4]}" CHECKPOINT="$CHECKPOINT" bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!;echo "$PID">"$PID_FILE";sleep 1
if ! kill -0 "$PID" 2>/dev/null && test ! -f "$TMP_ROOT/121R2S_SUMMARY.txt";then fail 150 "BACKGROUND_DEEP_CANARY_DID_NOT_START";fi
{ echo "STAGE_121R2S_R2_LAUNCH_STATUS=PASS";echo "ACTION_LEVEL_PHYSICS_SUPPORT_BOUND=true";echo "DEEP_QUERY_CONFIG=32_BY_0.995";echo "PHYSICAL_THRESHOLDS_CHANGED=false";echo "TERMINAL_INFORMATION_USED=false";echo "GPU_CANARY_LAUNCHED=true";echo "PID=$PID";echo "PID_FILE=$PID_FILE";echo "NOHUP_LOG=$NOHUP";echo "RUN_SUMMARY=$TMP_ROOT/121R2S_SUMMARY.txt";echo "AUDIT=$AUDIT";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "NEXT_STAGE_AFTER_YIELD=121R2T_WIRE_MIXED_TIER_WAVE_SCHEDULER_AND_EXECUTE_CONTINUATION_CANARY";}|tee "$SUMMARY"
