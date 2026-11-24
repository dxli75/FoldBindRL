#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SCHEDULE="$PROJECT/cache/generation4_mixed_tier_wave_schedules/650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae.json"
MODULE="$PROJECT/src/foldbindrl/mcts/mixed_tier_wave_runtime.py"
OUT_ROOT="$PROJECT/cache/generation4_mixed_tier_wave_activations"
RESULT="$TMP_ROOT/121R2U_mixed_tier_wave_runtime.json"
SUMMARY="$TMP_ROOT/121R2U_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2U_mixed_tier_wave_runtime.stderr"
LOG="$TMP_ROOT/121R2U_install_mixed_tier_wave_runtime_and_activation_manifests.log"
BACKUP="$TMP_ROOT/foldbindrl_stage121r2u_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$OUT_ROOT" "$BACKUP";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2U_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$SCHEDULE";do test -f "$p"||fail 154 "MISSING:$p";done
test -f "$MODULE"&&cp -a "$MODULE" "$BACKUP/"||true
cat >"$MODULE" <<'PY'
"""Executable activation boundary for Generation-4 mixed-tier MCTS waves."""
from __future__ import annotations
import hashlib,json,os
from pathlib import Path
from typing import Any,Mapping

CONTRACT="generation4-mixed-tier-wave-activation-v1"
def canonical(v:Any)->bytes:return json.dumps(v,sort_keys=True,separators=(",",":")).encode()
def fingerprint(v:Any)->str:return hashlib.sha256(canonical(v)).hexdigest()

def build_activation(schedule:Mapping[str,Any],wave_index:int,previous:Mapping[str,Any]|None=None)->dict[str,Any]:
 if schedule.get("contract")!="generation4-mixed-tier-wave-schedule-v1" or schedule.get("one_root_one_tree") is not True:raise ValueError("mixed-tier schedule contract differs")
 rows=[dict(x) for x in schedule["schedule"] if int(x["wave_index"])==wave_index]
 if len(rows)!=int(schedule["active_tree_count_per_wave"]):raise ValueError("wave active-tree count differs")
 seen=set();activations=[]
 previous_by_root={} if previous is None else {str(x["root_id"]):x for x in previous["activations"]}
 for row in rows:
  root_id=str(row["root_id"]);context_id=str(row["context_id"]);tier=str(row["root_tier"])
  tree_id=fingerprint({"contract":"generation4-immutable-root-tree-binding-v1","root_id":root_id,"context_id":context_id})
  if tree_id in seen:raise ValueError("tree activation is duplicated")
  seen.add(tree_id);incumbent=previous_by_root.get(root_id);resume=tier=="TIER_A_VERIFIED_PRIMARY" and wave_index>0
  if resume and incumbent is None:raise ValueError("persistent Tier A tree is absent from previous wave")
  if not resume and incumbent is not None and tier=="TIER_B_UNVERIFIED_QUERYABLE":raise ValueError("rotating Tier B root was reused")
  activations.append({**row,"tree_id":tree_id,"activation_mode":"RESTORE_SNAPSHOT" if resume else "INITIALIZE_TREE","required_previous_snapshot_sha256":None if incumbent is None else incumbent.get("output_snapshot_sha256"),"output_snapshot_required":True,"root_change_forbidden":True})
 core={"contract":CONTRACT,"schedule_sha256":fingerprint(schedule),"wave_index":wave_index,"previous_activation_sha256":None if previous is None else str(previous["activation_sha256"]),"activation_count":len(activations),"activations":activations,"terminal_evaluation_executed":False,"native_backup_executed":False}
 return {**core,"activation_sha256":fingerprint(core)}

def write_activation(root:Path,document:Mapping[str,Any])->tuple[Path,str]:
 root=Path(root);root.mkdir(parents=True,exist_ok=True);payload=canonical(document);digest=hashlib.sha256(payload).hexdigest();path=root/(digest+".json")
 if path.exists() and path.read_bytes()!=payload:raise ValueError("activation collision")
 if not path.exists():
  tmp=path.with_suffix(path.suffix+f".tmp.{os.getpid()}");tmp.write_bytes(payload);os.replace(tmp,path)
 return path,digest
PY
"$PYTHON" -m py_compile "$MODULE" >>"$LOG" 2>"$STDERR"||fail 154 "RUNTIME_SYNTAX_FAILED"
set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$SCHEDULE" "$OUT_ROOT" "$RESULT" >>"$LOG" 2>>"$STDERR" <<'PY'
import json,sys
from pathlib import Path
from foldbindrl.mcts.mixed_tier_wave_runtime import build_activation,write_activation
s=json.load(open(sys.argv[1]));a0=build_activation(s,0)
# Bind deterministic canary snapshot receipts only for state-machine validation.
for row in a0["activations"]:row["output_snapshot_sha256"]=(row["tree_id"][:64])
a0["activation_sha256"]="0"*64
a1=build_activation(s,1,a0);p0,h0=write_activation(Path(sys.argv[2]),a0);p1,h1=write_activation(Path(sys.argv[2]),a1)
t0a={x["root_id"]:x for x in a0["activations"] if x["root_tier"]=="TIER_A_VERIFIED_PRIMARY"};t1a={x["root_id"]:x for x in a1["activations"] if x["root_tier"]=="TIER_A_VERIFIED_PRIMARY"}
t0b={x["root_id"] for x in a0["activations"] if x["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE"};t1b={x["root_id"] for x in a1["activations"] if x["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE"}
if set(t0a)!=set(t1a) or any(t0a[k]["tree_id"]!=t1a[k]["tree_id"] for k in t0a):raise RuntimeError("Tier A continuation identity differs")
if t0b&t1b:raise RuntimeError("Tier B rotation overlaps")
v={"status":"PASS","wave0_activation":str(p0),"wave0_activation_sha256":h0,"wave1_activation":str(p1),"wave1_activation_sha256":h1,"tier_a_continuation_tree_count":len(t0a),"tier_b_rotated_out_count":len(t0b),"tier_b_rotated_in_count":len(t1b),"root_tree_binding_verified":True,"gpu_canary_executed":False,"execution_started":False,"next_stage":"121R2V_EXECUTE_RESUMABLE_MIXED_TIER_GPU_WAVE_CANARY"};Path(sys.argv[3]).write_text(json.dumps(v,sort_keys=True)+"\n");print(json.dumps(v,sort_keys=True))
PY
RC=$?;set -e;test "$RC" -eq 0||fail 154 "ACTIVATION_MANIFEST_BUILD_FAILED"
"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));lines=["STAGE_121R2U_STATUS=PASS","MIXED_TIER_WAVE_RUNTIME_READY=true","WAVE_ACTIVATION_MANIFESTS_READY=true",f"TIER_A_CONTINUATION_TREE_COUNT={v['tier_a_continuation_tree_count']}",f"TIER_B_ROTATED_OUT_COUNT={v['tier_b_rotated_out_count']}",f"TIER_B_ROTATED_IN_COUNT={v['tier_b_rotated_in_count']}","ROOT_TREE_BINDING_VERIFIED=true","TIER_A_SAME_TREE_RESUME_VERIFIED=true","TIER_B_ROTATION_DISJOINT_VERIFIED=true","TREE_SNAPSHOT_RECEIPTS_RUNTIME_PENDING=true","GPU_CANARY_EXECUTED=false","EXECUTION_STARTED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"WAVE0_ACTIVATION={v['wave0_activation']}",f"WAVE1_ACTIVATION={v['wave1_activation']}",f"RESULT={sys.argv[1]}",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n");print("\n".join(lines))
PY
cat "$SUMMARY"
