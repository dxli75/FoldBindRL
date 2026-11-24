#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
RUNNER="$PROJECT/scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py"
ACT="$PROJECT/cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json"
QUERY="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
DRIVER="$PROJECT/scripts/diagnostics/run_r2v_r3_wave0_tier_b_snapshot_canary.py"
PID_FILE="$OUT/121R2V_R3_wave0_tier_b.pid"
NOHUP_LOG="$OUT/121R2V_R3_wave0_tier_b.nohup"

cd "$PROJECT"
for p in "$RUNNER" "$ACT" "$QUERY" "$CONFIG"; do [[ -f "$p" ]] || { echo "MISSING=$p" >&2; exit 144; }; done

"$PYTHON" - "$DRIVER" <<'PY'
from pathlib import Path
import sys
path=Path(sys.argv[1])
path.write_text(r'''from __future__ import annotations
import hashlib,json,os,subprocess,sys
from pathlib import Path

def main():
 project=Path(os.environ["PROJECT"]); py=os.environ["PYTHON"]; out=Path("/tmp/a_x")
 cfg=json.loads((project/"configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json").read_text())
 act=json.loads((project/"cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json").read_text())
 query_path=project/"cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
 query=json.loads(query_path.read_text()); by_root={str(x["portfolio_root_id"]):x for x in query["records"]}
 rows=[x for x in act["activations"] if x["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE"]
 if len(rows)!=4 or any(int(x["simulation_budget"])!=2 for x in rows): raise RuntimeError("Wave0 Tier B activation differs")
 selected=[by_root[str(x["root_id"])] for x in rows]
 artifacts=cfg["artifacts"]; pack=cfg["on_demand_packing"]
 checkpoint=project/"checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
 outputs=[]
 for batch_index,start in enumerate((0,2)):
  subset={**query,"records":selected[start:start+2],"context_count":2,"unknown_queryable_action_count":sum(int(x["unknown_queryable_action_count"]) for x in selected[start:start+2])}
  q=out/f"121R2V_R3_tier_b_batch{batch_index}.json"; q.write_text(json.dumps(subset,sort_keys=True)+"\n")
  result=out/f"121R2V_R3_tier_b_batch{batch_index}_result.json"
  cmd=[py,str(project/"scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py"),
   "--project",str(project),"--source",str(project/artifacts["context"]),"--queryable",str(q),
   "--verified",str(project/artifacts["verified_contexts"]),
   "--mask",str(project/"cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"),
   "--field",str(project/artifacts["field"]),"--scaffold",str(project/artifacts["scaffold_root"]),
   "--receptor",str(pack["receptor"]),"--index",str(pack["rotamer_index_artifact"]),
   "--audit",str(pack["geometry_audit"]),"--checkpoint",str(checkpoint),"--output",str(result)]
  env=dict(os.environ);env["CUDA_VISIBLE_DEVICES"]="3"
  run=subprocess.run(cmd,env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  (out/f"121R2V_R3_tier_b_batch{batch_index}.stderr").write_text(run.stderr)
  if run.returncode: raise RuntimeError(f"Tier B GPU batch {batch_index} failed rc={run.returncode}")
  outputs.append(json.loads(result.read_text()))
 snapshots=[s for x in outputs for s in x["snapshots"]]
 if len(snapshots)!=4 or len({s["root_id"] for s in snapshots})!=4: raise RuntimeError("Tier B snapshot inventory differs")
 root_order=[str(x["root_id"]) for x in rows]
 if {s["root_id"] for s in snapshots}!=set(root_order): raise RuntimeError("Tier B activation/snapshot roots differ")
 store=project/"cache/generation4_resumable_puct_tree_snapshots";store.mkdir(parents=True,exist_ok=True)
 paths=[]
 for s in snapshots:
  digest=str(s["snapshot_fingerprint"]);payload=json.dumps(s,sort_keys=True,separators=(",",":")).encode();p=store/(digest+".json")
  if p.exists() and p.read_bytes()!=payload: raise RuntimeError("snapshot collision")
  if not p.exists():
   t=p.with_suffix(p.suffix+f".tmp.{os.getpid()}");t.write_bytes(payload);os.replace(t,p)
  paths.append(str(p))
 result={"status":"PASS","contract":"stage121r2v-r3-wave0-tier-b-snapshot-canary-v1","wave_index":0,"tier_b_tree_count":4,"simulation_count":4,"snapshot_count":4,"snapshot_paths":paths,"snapshot_fingerprints":[s["snapshot_fingerprint"] for s in snapshots],"root_ids":root_order,"terminal_evaluation_executed":False,"native_backup_executed":False,"replay_built":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R2V_R4_EXECUTE_WAVE0_TIER_A_AND_COMPLETE_WAVE0_RECEIPTS"}
 (out/"121R2V_R3_wave0_tier_b_snapshot_canary.json").write_text(json.dumps(result,sort_keys=True)+"\n")
 (out/"121R2V_R3_SUMMARY.txt").write_text("STAGE_121R2V_R3_STATUS=PASS\nWAVE0_TIER_B_GPU_CANARY_COMPLETE=true\nTIER_B_TREE_COUNT=4\nTREE_SNAPSHOT_COUNT=4\nTERMINAL_EVALUATION_EXECUTED=false\nNATIVE_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R2V_R4_EXECUTE_WAVE0_TIER_A_AND_COMPLETE_WAVE0_RECEIPTS\n")
if __name__=="__main__": main()
''',encoding="utf-8")
PY

"$PYTHON" -m py_compile "$DRIVER"
rm -f "$PID_FILE"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" "$PYTHON" "$DRIVER" >"$NOHUP_LOG" 2>&1 &
PID=$!
printf '%s\n' "$PID" > "$PID_FILE"
cat > "$OUT/121R2V_R3_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R3_LAUNCH_STATUS=PASS
BACKGROUND_WAVE0_TIER_B_GPU_CANARY_LAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
RUN_SUMMARY=$OUT/121R2V_R3_SUMMARY.txt
TIER_B_TREE_COUNT=4
EXPECTED_SNAPSHOT_COUNT=4
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R3_LAUNCH_SUMMARY.txt"
